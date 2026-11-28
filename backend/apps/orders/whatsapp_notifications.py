"""Automatic WhatsApp messages caused by order assignment."""

from __future__ import annotations

import base64
import binascii
import logging
import uuid
from pathlib import Path

from django.conf import settings
from django.db import transaction

from apps.accounts.models import User
from apps.conversations.models import Conversation, Message

from .models import Order

log = logging.getLogger(__name__)
_ASSIGNMENT_NAMESPACE = uuid.UUID("f03cf405-774b-4514-b10b-f4eab0bd71c7")
_IMAGE_TYPES = {
    "data:image/jpeg;base64": ("jpg", "image/jpeg"),
    "data:image/png;base64": ("png", "image/png"),
    "data:image/webp;base64": ("webp", "image/webp"),
}


def _conversation_for(order: Order) -> Conversation | None:
    conversations = Conversation.objects.filter(
        organization_id=order.organization_id,
        contact_id=order.contact_id,
        kind="private",
        instance__is_active=True,
    )
    if order.conversation_id:
        selected = conversations.filter(pk=order.conversation_id).first()
        if selected:
            return selected
    return conversations.order_by("-last_message_at", "-id").first()


def _decode_photo(photo: str) -> tuple[bytes, str, str] | None:
    try:
        header, encoded = photo.split(",", 1)
        extension, mime_type = _IMAGE_TYPES[header]
        raw = base64.b64decode(encoded, validate=True)
    except (ValueError, KeyError, binascii.Error):
        return None
    return raw, extension, mime_type


def _caption(order: Order, assignee: User) -> str:
    try:
        return settings.WHATSAPP_ASSIGNMENT_MESSAGE_TEMPLATE.format(
            employee_name=assignee.full_name.strip() or "наш сотрудник",
            employee_position=assignee.position.strip(),
            order_number=order.number,
            order_title=order.title,
        ).strip()
    except (KeyError, ValueError):
        log.exception("Invalid WHATSAPP_ASSIGNMENT_MESSAGE_TEMPLATE")
        return (
            f"Здравствуйте! Ваш заказ №{order.number} принял сотрудник "
            f"{assignee.full_name.strip() or 'нашей компании'}."
        )


def queue_assignment_introduction(*, order: Order, assignee: User) -> Message | None:
    """Persist one photo introduction for this exact assignment version."""
    conversation = _conversation_for(order)
    decoded = _decode_photo(assignee.photo)
    if conversation is None or decoded is None:
        log.warning(
            "Assignment WhatsApp introduction skipped: order=%s conversation=%s photo=%s",
            order.id,
            bool(conversation),
            bool(decoded),
        )
        return None

    event_key = (
        f"organization:{order.organization_id}:order:{order.id}:version:{order.version}:assignee:{assignee.id}"
    )
    client_message_id = uuid.uuid5(
        _ASSIGNMENT_NAMESPACE,
        f"{event_key}:photo",
    )
    existing = Message.objects.filter(
        organization_id=order.organization_id, client_message_id=client_message_id
    ).first()
    if existing:
        return existing

    raw, extension, mime_type = decoded
    directory = Path(settings.MEDIA_ROOT) / "chats" / str(conversation.id)
    directory.mkdir(parents=True, exist_ok=True)
    filename = f"employee_{assignee.id}_{client_message_id.hex}.{extension}"
    path = directory / filename
    path.write_bytes(raw)
    caption = _caption(order, assignee)
    message = Message.objects.create(
        organization_id=order.organization_id,
        conversation=conversation,
        direction=Message.OUT,
        sender_user=assignee,
        type="image",
        text="",
        payload={
            "local_media_url": f"/media/chats/{conversation.id}/{filename}",
            "file_name": filename,
            "mime_type": mime_type,
            "size_bytes": len(raw),
            "assignment_introduction": {
                "order_id": order.id,
                "order_version": order.version,
                "assignee_id": assignee.id,
            },
        },
        status="pending",
        client_message_id=client_message_id,
    )
    text_message = Message.objects.create(
        organization_id=order.organization_id,
        conversation=conversation,
        direction=Message.OUT,
        sender_user=assignee,
        type="text",
        text=caption,
        payload={
            "assignment_introduction": {
                "order_id": order.id,
                "order_version": order.version,
                "assignee_id": assignee.id,
            }
        },
        status="pending",
        client_message_id=uuid.uuid5(_ASSIGNMENT_NAMESPACE, f"{event_key}:text"),
    )
    from apps.conversations.services import _bump_conversation

    _bump_conversation(conversation, caption[:200])

    def _enqueue() -> None:
        from apps.conversations.services import _enqueue_safely
        from apps.whatsapp.tasks import send_file_task, send_message_task

        _enqueue_safely(send_file_task, message.id, str(path))
        try:
            send_message_task.apply_async(args=[text_message.id], countdown=2)
        except Exception:
            log.exception("Could not enqueue assignment introduction text")

    transaction.on_commit(_enqueue)
    return message
