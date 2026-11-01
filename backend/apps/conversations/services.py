"""Отправка сообщений сотрудником через нашу отправку в Green API."""

from __future__ import annotations

import os
import logging
import shutil
import uuid
from datetime import timedelta
from pathlib import Path

from django.conf import settings
from django.core import signing
from django.db import transaction
from django.utils import timezone

from apps.accounts.models import User
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.realtime.services import emit

from .models import Conversation, Message
from .policy import can_send

log = logging.getLogger(__name__)


def _enqueue_safely(task, *args) -> None:
    """Do not turn a committed message into an HTTP 500 when the broker is down."""
    try:
        task.delay(*args)
    except Exception:
        log.exception("Could not enqueue WhatsApp task; recovery will retry it")


def _get_conversation(actor: User, conversation_id: int) -> Conversation:
    conv = Conversation.objects.filter(
        pk=conversation_id, organization_id=actor.organization_id
    ).first()
    if conv is None:
        raise NotFound()
    if not can_send(actor, conv):
        raise Forbidden(code="forbidden", title="Нет доступа к диалогу")
    return conv


def send_text(
    *,
    actor: User,
    conversation_id: int,
    text: str,
    client_message_id: uuid.UUID | None = None,
    quoted_message_id: int | None = None,
) -> Message:
    text = text.strip()
    if not text:
        raise ValidationFailed({"text": [{"code": "required", "message": "Пустое сообщение"}]})
    conv = _get_conversation(actor, conversation_id)
    with transaction.atomic():
        quoted = None
        if quoted_message_id:
            quoted = Message.objects.filter(
                pk=quoted_message_id, conversation=conv, deleted_at__isnull=True
            ).first()
            if quoted is None or not quoted.provider_message_id or quoted.type == "call":
                raise ValidationFailed(
                    {
                        "quoted_message_id": [
                            {"code": "invalid", "message": "Сообщение недоступно для ответа"}
                        ]
                    }
                )
        if client_message_id:
            existing = Message.objects.filter(
                organization_id=actor.organization_id, client_message_id=client_message_id
            ).first()
            if existing:
                return existing
        msg = Message.objects.create(
            organization_id=actor.organization_id,
            conversation=conv,
            direction=Message.OUT,
            sender_user=actor,
            type="text",
            text=text,
            quoted=quoted,
            status="pending",
            client_message_id=client_message_id or uuid.uuid4(),
        )
        _bump_conversation(conv, text[:200])

        def _fire():
            from apps.whatsapp.tasks import send_message_task

            _enqueue_safely(send_message_task, msg.id)

        transaction.on_commit(_fire)

    return msg


def send_file(
    *,
    actor: User,
    conversation_id: int,
    file,
    caption: str = "",
    client_message_id: uuid.UUID | None = None,
    voice: bool = False,
) -> Message:
    conv = _get_conversation(actor, conversation_id)
    if not file:
        raise ValidationFailed({"file": [{"code": "required", "message": "Файл обязателен"}]})
    if file.size > 15 * 1024 * 1024:
        raise ValidationFailed({"file": [{"code": "too_large", "message": "Не больше 15 MB"}]})

    kind = _guess_kind(file.content_type or "")
    if voice:
        if kind != "audio":
            raise ValidationFailed(
                {"file": [{"code": "invalid", "message": "Голосовое должно быть аудиофайлом"}]}
            )
        kind = "voice"
    media_dir = settings.MEDIA_ROOT / "chats" / str(conv.id)
    os.makedirs(media_dir, exist_ok=True)
    stored = f"{uuid.uuid4()}_{os.path.basename(file.name)[:64]}"
    dest = media_dir / stored
    with open(dest, "wb") as f:
        for chunk in file.chunks():
            f.write(chunk)
    local_url = f"/media/chats/{conv.id}/{stored}"

    with transaction.atomic():
        if client_message_id:
            existing = Message.objects.filter(
                organization_id=actor.organization_id, client_message_id=client_message_id
            ).first()
            if existing:
                return existing
        msg = Message.objects.create(
            organization_id=actor.organization_id,
            conversation=conv,
            direction=Message.OUT,
            sender_user=actor,
            type=kind,
            text=caption or "",
            payload={
                "local_media_url": local_url,
                "file_name": file.name,
                "mime_type": file.content_type or "",
                "size_bytes": file.size,
            },
            status="pending",
            client_message_id=client_message_id or uuid.uuid4(),
        )
        _bump_conversation(conv, f"[{kind}] {caption or file.name}"[:200])

        def _fire():
            from apps.whatsapp.tasks import send_file_task

            _enqueue_safely(send_file_task, msg.id, str(dest))

        transaction.on_commit(_fire)

    return msg


def send_location(
    *,
    actor: User,
    conversation_id: int,
    latitude: float,
    longitude: float,
    name: str = "",
    client_message_id: uuid.UUID | None = None,
) -> Message:
    conv = _get_conversation(actor, conversation_id)
    with transaction.atomic():
        if client_message_id:
            existing = Message.objects.filter(
                organization_id=actor.organization_id, client_message_id=client_message_id
            ).first()
            if existing:
                return existing
        msg = Message.objects.create(
            organization_id=actor.organization_id,
            conversation=conv,
            direction=Message.OUT,
            sender_user=actor,
            type="location",
            text=name or "",
            payload={"latitude": latitude, "longitude": longitude, "location_name": name},
            status="pending",
            client_message_id=client_message_id or uuid.uuid4(),
        )
        _bump_conversation(conv, f"📍 {name or 'Локация'}"[:200])

        def _fire():
            from apps.whatsapp.tasks import send_location_task

            _enqueue_safely(send_location_task, msg.id)

        transaction.on_commit(_fire)

    return msg


def send_structured(*, actor: User, conversation_id: int, data: dict) -> Message:
    from apps.contacts.models import Contact

    conv = _get_conversation(actor, conversation_id)
    kind, text, payload = "", "", {}
    if data.get("contact_id"):
        contact = Contact.objects.filter(
            pk=data["contact_id"], organization_id=actor.organization_id
        ).first()
        phone = contact.phones.order_by("-is_primary", "id").first() if contact else None
        if phone is None:
            raise ValidationFailed(
                {"contact_id": [{"code": "invalid", "message": "У контакта нет номера"}]}
            )
        kind = "contact"
        text = f"{contact.display_name}\n{phone.e164}"
        payload = {
            "contact": {
                "phoneContact": int(phone.e164.lstrip("+")),
                "firstName": contact.display_name,
            }
        }
    elif data.get("poll_question"):
        options = data.get("poll_options", [])
        if not 2 <= len(options) <= 12 or len(set(options)) != len(options):
            raise ValidationFailed(
                {"poll_options": [{"code": "invalid", "message": "Нужны 2–12 разных вариантов"}]}
            )
        kind, text = "poll", data["poll_question"]
        payload = {"poll_options": options, "multiple_answers": data.get("multiple_answers", False)}
    else:
        original = (
            Message.objects.select_related("conversation")
            .filter(
                pk=data.get("forward_message_id"),
                organization_id=actor.organization_id,
                deleted_at__isnull=True,
            )
            .first()
        )
        if original is None or not original.provider_message_id:
            raise NotFound()
        _get_conversation(actor, original.conversation_id)
        if original.conversation.instance_id != conv.instance_id:
            raise ValidationFailed(
                {
                    "forward_message_id": [
                        {
                            "code": "invalid",
                            "message": "Пересылка возможна в пределах одного WhatsApp-аккаунта",
                        }
                    ]
                }
            )
        kind, text = original.type, original.text
        payload = {
            key: value
            for key, value in (original.payload or {}).items()
            if key not in {"message_action", "hidden_user_ids", "local_media_url"}
        }
        local = (original.payload or {}).get("local_media_url")
        if local:
            root = Path(settings.MEDIA_ROOT).resolve()
            source = (root / local.removeprefix("/media/")).resolve()
            if source.is_relative_to(root) and source.is_file():
                directory = root / "chats" / str(conv.id)
                directory.mkdir(parents=True, exist_ok=True)
                filename = f"{uuid.uuid4()}_{source.name}"
                shutil.copyfile(source, directory / filename)
                payload["local_media_url"] = f"/media/chats/{conv.id}/{filename}"
        payload.update(
            {
                "forward_chat_id": original.conversation.wa_chat_id,
                "forward_provider_id": original.provider_message_id,
            }
        )
    with transaction.atomic():
        msg = Message.objects.create(
            organization_id=actor.organization_id,
            conversation=conv,
            direction="out",
            sender_user=actor,
            type=kind,
            text=text,
            payload=payload,
            status="pending",
            client_message_id=data.get("client_message_id") or uuid.uuid4(),
        )
        _bump_conversation(conv, (text or f"[{kind}]")[:200])
        from apps.whatsapp.tasks import send_structured_task

        transaction.on_commit(lambda: _enqueue_safely(send_structured_task, msg.id))
        return msg


def mark_read(*, actor: User, conversation_id: int) -> None:
    _get_conversation(actor, conversation_id)
    Conversation.objects.filter(pk=conversation_id, organization_id=actor.organization_id).update(
        unread_count=0
    )


def archive_conversation(*, actor: User, conversation_id: int) -> None:
    if not actor.is_admin:
        raise Forbidden(code="forbidden_role", title="Только администратор")
    conv = _get_conversation(actor, conversation_id)
    if conv.is_archived:
        return
    conv.is_archived = True
    conv.unread_count = 0
    conv.save(update_fields=["is_archived", "unread_count", "updated_at"])
    emit(
        organization_id=actor.organization_id,
        type="conversation.updated",
        data={"conversation_id": conv.id},
        to_all=True,
    )


def chat_media_path(*, conversation_id: int, filename: str, token: str) -> Path:
    try:
        claims = signing.loads(token, salt="chat-media", max_age=600)
    except signing.BadSignature as exc:
        raise Forbidden(title="Ссылка на файл истекла или недействительна") from exc
    if claims.get("conversation_id") != conversation_id or claims.get("filename") != filename:
        raise Forbidden()
    actor = User.objects.filter(pk=claims.get("user_id"), is_active=True).first()
    if actor is None:
        raise Forbidden()
    conv = _get_conversation(actor, conversation_id)
    local = f"/media/chats/{conv.id}/{filename}"
    msg = Message.objects.filter(
        conversation=conv, deleted_at__isnull=True, payload__local_media_url=local
    ).first()
    if msg is None or actor.id in (msg.payload or {}).get("hidden_user_ids", []):
        raise NotFound()
    root = Path(settings.MEDIA_ROOT).resolve()
    path = (root / "chats" / str(conv.id) / filename).resolve()
    if not path.is_relative_to(root) or not path.is_file():
        raise NotFound()
    return path


def request_message_action(
    *, actor: User, conversation_id: int, message_id: int, action: str, text: str = ""
) -> Message:
    conv = _get_conversation(actor, conversation_id)
    with transaction.atomic():
        msg = Message.objects.select_for_update().filter(pk=message_id, conversation=conv).first()
        if msg is None:
            raise NotFound()
        if action == "hide":
            payload = dict(msg.payload or {})
            payload["hidden_user_ids"] = list(set(payload.get("hidden_user_ids", []) + [actor.id]))
            msg.payload = payload
            msg.save(update_fields=["payload", "updated_at"])
            return msg
        if msg.direction != Message.OUT or msg.sender_user_id != actor.id:
            raise Forbidden(title="Можно изменять только свои исходящие сообщения")
        if action == "retry":
            if msg.status != "failed" or msg.deleted_at:
                raise Conflict(
                    "retry_unavailable", "Повтор доступен только для неотправленного сообщения"
                )
            payload = dict(msg.payload or {})
            payload.pop("send_error", None)
            payload.pop("send_error_code", None)
            if msg.provider_message_id:
                payload["previous_provider_message_id"] = msg.provider_message_id
            msg.payload = payload
            msg.provider_message_id = None
            msg.status = "pending"
            msg.save(update_fields=["payload", "provider_message_id", "status", "updated_at"])
            from apps.whatsapp.tasks import (
                send_file_task,
                send_location_task,
                send_message_task,
                send_structured_task,
            )

            if payload.get("forward_provider_id") or msg.type in {"contact", "poll"}:
                transaction.on_commit(lambda: _enqueue_safely(send_structured_task, msg.id))
            elif msg.type == "text":
                transaction.on_commit(lambda: _enqueue_safely(send_message_task, msg.id))
            elif msg.type == "location":
                transaction.on_commit(lambda: _enqueue_safely(send_location_task, msg.id))
            else:
                local = str(payload.get("local_media_url", ""))
                root = Path(settings.MEDIA_ROOT).resolve()
                file_path = (root / "chats" / str(conv.id) / local.rsplit("/", 1)[-1]).resolve()
                if (
                    not local.startswith(f"/media/chats/{conv.id}/")
                    or not file_path.is_relative_to(root)
                    or not file_path.is_file()
                ):
                    raise Conflict("media_unavailable", "Файл для повторной отправки недоступен")
                transaction.on_commit(
                    lambda: _enqueue_safely(send_file_task, msg.id, str(file_path))
                )
            return msg
        if msg.deleted_at or not msg.provider_message_id:
            raise Conflict("message_unavailable", "Сообщение ещё не отправлено или уже удалено")
        age = timezone.now() - (msg.provider_timestamp or msg.created_at)
        if action not in {"edit", "delete"}:
            raise NotFound()
        if action == "edit" and (
            msg.type != "text"
            or not text.strip()
            or len(text) > 4096
            or age > timedelta(minutes=15)
        ):
            raise ValidationFailed(
                {
                    "text": [
                        {
                            "code": "invalid",
                            "message": "Текст можно изменить в течение 15 минут после отправки",
                        }
                    ]
                }
            )
        if action == "delete" and age > timedelta(hours=60):
            raise Conflict("delete_window_expired", "Удаление у всех доступно в течение 60 часов")
        payload = dict(msg.payload or {})
        previous = payload.get("message_action", {})
        if previous.get("state") in {"pending", "processing", "accepted", "unknown"}:
            raise Conflict(
                "action_in_progress", "Предыдущее действие ещё выполняется или требует проверки"
            )
        operation = str(uuid.uuid4())
        payload["message_action"] = {
            "id": operation,
            "kind": action,
            "state": "pending",
            "text": text.strip(),
        }
        msg.payload = payload
        msg.save(update_fields=["payload", "updated_at"])
        from apps.whatsapp.tasks import message_action_task

        transaction.on_commit(lambda: _enqueue_safely(message_action_task, msg.id, operation))
        return msg


# ---- helpers ----------------------------------------------------------


def _bump_conversation(conv: Conversation, preview: str) -> None:
    conv.last_message_at = timezone.now()
    conv.last_message_preview = preview
    conv.is_archived = False
    conv.save(
        update_fields=["last_message_at", "last_message_preview", "is_archived", "updated_at"]
    )


def _guess_kind(mime: str) -> str:
    if mime.startswith("image/"):
        return "image"
    if mime.startswith("video/"):
        return "video"
    if mime.startswith("audio/"):
        return "audio"
    return "document"


# backward-compat alias
send_message = send_text
