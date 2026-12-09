"""
Обработчики входящих webhook по typeWebhook.
Все создают/обновляют Conversation, Message. Для приватного chatId ищут/создают Contact.
"""

from __future__ import annotations

import logging
import re
from datetime import UTC, datetime
from typing import Any

from django.db import transaction
from django.core.cache import cache
from django.utils import timezone

from apps.contacts.models import Contact, ContactPhone
from apps.realtime.services import emit

from .models import InboundWebhook, WhatsAppInstance

log = logging.getLogger(__name__)

STATUS_ORDER = ["pending", "sending", "sent", "delivered", "read", "unknown", "failed"]


def is_bad_contact_error(value: Any) -> bool:
    """Recognize Wazzup's BAD_CONTACT across immediate and webhook payload shapes."""
    if isinstance(value, dict):
        return any(is_bad_contact_error(item) for item in value.values())
    if isinstance(value, (list, tuple)):
        return any(is_bad_contact_error(item) for item in value)
    if isinstance(value, str):
        return value.strip().lower().replace("-", "_") == "bad_contact"
    return False


def dispatch(webhook: InboundWebhook) -> str:
    """Возвращает финальный статус InboundWebhook (processed/ignored)."""
    if webhook.instance.provider == WhatsAppInstance.WAZZUP:
        return _dispatch_wazzup(webhook.instance, webhook.payload)
    body = webhook.payload
    t = body.get("typeWebhook")
    if body.get("messageData", {}).get("typeMessage") in {"editedMessage", "deletedMessage"}:
        _message_mutation(webhook.instance, body)
        return InboundWebhook.PROCESSED
    handler = _HANDLERS.get(t)
    if handler is None:
        return InboundWebhook.IGNORED
    handler(webhook.instance, body)
    return InboundWebhook.PROCESSED


def _dispatch_wazzup(instance: WhatsAppInstance, body: dict[str, Any]) -> str:
    """Normalize one Wazzup v3 event into the existing conversation pipeline."""
    event = body.get("wazzup_event")
    data = body.get("data", {})
    if event == "status":
        _status(instance, {
            "idMessage": data.get("messageId"),
            "status": "failed" if data.get("status") == "error" else data.get("status"),
            "error": data,
        })
        return InboundWebhook.PROCESSED
    if event == "channel":
        _state_instance_changed(instance, {"state": data.get("state")})
        return InboundWebhook.PROCESSED
    if event != "message" or not data.get("messageId"):
        return InboundWebhook.IGNORED

    stamp = data.get("dateTime")
    try:
        timestamp = datetime.fromisoformat(str(stamp).replace("Z", "+00:00")).timestamp()
    except (TypeError, ValueError):
        timestamp = timezone.now().timestamp()
    raw_chat_id = str(data.get("chatId") or "")
    is_group = data.get("chatType") == "whatsgroup"
    chat_id = raw_chat_id if is_group else f"{raw_chat_id}@c.us"
    if data.get("isDeleted") or data.get("isEdited"):
        deleted = bool(data.get("isDeleted"))
        _message_mutation(
            instance,
            {
                "timestamp": timestamp,
                "senderData": {"chatId": chat_id},
                "messageData": {
                    "typeMessage": "deletedMessage" if deleted else "editedMessage",
                    ("deletedMessageData" if deleted else "editedMessageData"): {
                        "stanzaId": data["messageId"],
                        "textMessage": data.get("text", ""),
                    },
                },
            },
        )
        return InboundWebhook.PROCESSED

    kind = data.get("type", "text")
    message_data: dict[str, Any] = {"typeMessage": {
        "text": "textMessage", "image": "imageMessage", "audio": "audioMessage",
        "video": "videoMessage", "document": "documentMessage", "vcard": "contactMessage",
        "geo": "locationMessage", "missing_call": "callMessage",
    }.get(kind, "unsupported")}
    if kind == "text":
        message_data["textMessageData"] = {"textMessage": data.get("text", "")}
    elif kind == "geo":
        text = str(data.get("text") or "")
        message_data["textMessageData"] = {"textMessage": text}
        coordinates = wazzup_coordinates(text)
        if coordinates is not None:
            latitude, longitude = coordinates
            message_data["locationMessageData"] = {
                "latitude": latitude,
                "longitude": longitude,
            }
    elif kind == "missing_call":
        message_data["textMessageData"] = {"textMessage": "Пропущенный звонок"}
        message_data["call_status"] = "missed"
    elif kind == "vcard":
        message_data["contactMessageData"] = {
            "displayName": data.get("text") or "Контакт",
        }
    if data.get("contentUri"):
        message_data["fileMessageData"] = {
            "downloadUrl": data["contentUri"],
            "fileName": data.get("fileName", ""),
            "mimeType": data.get("mimeType", ""),
            "caption": data.get("text", ""),
        }
    if data.get("quotedMessage"):
        message_data["quoted_provider_id"] = data["quotedMessage"].get("messageId")
    contact = data.get("contact") or {}
    normalized = {
        "typeWebhook": "outgoingMessageReceived" if data.get("isEcho") else "incomingMessageReceived",
        "idMessage": data["messageId"],
        "timestamp": timestamp,
        "senderData": {
            "chatId": chat_id,
            "sender": chat_id,
            "senderName": contact.get("name") or data.get("authorName") or "",
            "chatName": contact.get("name") or "",
            "avatarUrl": contact.get("avatarUri") or "",
        },
        "messageData": message_data,
    }
    _incoming_message(instance, normalized, kind="group" if is_group else "private")
    if data.get("status") not in {None, "inbound"}:
        _status(instance, {
            "idMessage": data["messageId"],
            "status": "failed" if data["status"] == "error" else data["status"],
            "error": data,
        })
    return InboundWebhook.PROCESSED


def wazzup_coordinates(text: str) -> tuple[float, float] | None:
    match = re.search(
        r"https://(?:www\.)?google\.com/maps\?q=(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)",
        text,
    )
    if match is None:
        return None
    latitude, longitude = map(float, match.groups())
    if -90 <= latitude <= 90 and -180 <= longitude <= 180:
        return latitude, longitude
    return None


def _message_mutation(instance: WhatsAppInstance, body: dict[str, Any]) -> None:
    from apps.conversations.models import Message

    data = body.get("messageData", {})
    deleted = data.get("typeMessage") == "deletedMessage"
    change = data.get("deletedMessageData" if deleted else "editedMessageData", {})
    chat_id = body.get("senderData", {}).get("chatId")
    original = change.get("stanzaId")
    if not chat_id or not original:
        return
    stamp = datetime.fromtimestamp(float(body["timestamp"]), tz=UTC)
    with transaction.atomic():
        msg = (
            Message.objects.select_for_update()
            .filter(
                conversation__instance=instance,
                conversation__wa_chat_id=chat_id,
                provider_message_id=original,
            )
            .first()
        )
        if msg is None:
            return
        if deleted:
            msg.deleted_at = stamp
        elif not msg.deleted_at and (not msg.edited_at or stamp >= msg.edited_at):
            msg.text = str(change.get("textMessage", ""))
            msg.edited_at = stamp
        action = dict((msg.payload or {}).get("message_action", {}))
        if action:
            action["state"] = "confirmed"
            msg.payload = {**msg.payload, "message_action": action}
        msg.save(update_fields=["deleted_at", "edited_at", "text", "payload", "updated_at"])
        emit(
            organization_id=instance.organization_id,
            type="message.updated",
            data={"conversation_id": msg.conversation_id, "message_id": msg.id},
            to_all=True,
        )


def _incoming_message(
    instance: WhatsAppInstance, body: dict[str, Any], *, kind: str | None = None
) -> None:
    from apps.conversations.models import Conversation, Message

    sender = body.get("senderData", {})
    chat_id = sender.get("chatId") or ""
    if not chat_id:
        return
    if kind is None:
        kind = "group" if chat_id.endswith("@g.us") else "private"
    outgoing = body.get("typeWebhook") == "outgoingMessageReceived"
    peer_name = "" if outgoing else (sender.get("senderName") or "")
    avatar_url = str(sender.get("avatarUrl") or "")
    provider_id = body.get("idMessage")
    ts_raw = body.get("timestamp")
    ts = datetime.fromtimestamp(float(ts_raw), tz=UTC) if ts_raw else None

    msg_data = body.get("messageData", {})
    if kind == "private" and peer_name and sender.get("sender") == chat_id:
        msg_data = {**msg_data, "peer_name": peer_name}
    msg_type = msg_data.get("typeMessage", "text")
    text = ""
    if "textMessageData" in msg_data:
        text = msg_data["textMessageData"].get("textMessage", "")
    elif "extendedTextMessageData" in msg_data:
        text = msg_data["extendedTextMessageData"].get("text", "")

    # обогащаем payload полезными полями (URL медиа, координаты)
    if "fileMessageData" in msg_data:
        f = msg_data["fileMessageData"]
        msg_data.setdefault("download_url", f.get("downloadUrl"))
        msg_data.setdefault("file_name", f.get("fileName"))
        msg_data.setdefault("mime_type", f.get("mimeType"))
        if f.get("caption") and not text:
            text = f["caption"]
    if "locationMessageData" in msg_data:
        loc = msg_data["locationMessageData"]
        msg_data.setdefault("latitude", loc.get("latitude"))
        msg_data.setdefault("longitude", loc.get("longitude"))
        msg_data.setdefault("location_name", loc.get("nameLocation"))
    if "audioMessageData" in msg_data:
        a = msg_data["audioMessageData"]
        msg_data.setdefault("duration_ms", int(a.get("seconds") or 0) * 1000)
    if "pollMessageData" in msg_data:
        text = msg_data["pollMessageData"].get("name") or msg_data["pollMessageData"].get(
            "message", ""
        )
    if "contactMessageData" in msg_data:
        text = msg_data["contactMessageData"].get("displayName", "Контакт")

    with transaction.atomic():
        contact = None
        if kind == "private":
            phone = f"+{chat_id.split('@')[0]}"
            contact_phone = ContactPhone.objects.filter(
                organization_id=instance.organization_id, e164=phone
            ).first()
            if contact_phone is None:
                contact = Contact.objects.create(
                    organization_id=instance.organization_id,
                    display_name=peer_name or phone,
                )
                ContactPhone.objects.create(
                    organization_id=instance.organization_id,
                    contact=contact,
                    e164=phone,
                    is_primary=True,
                    wa_chat_id=chat_id,
                )
            else:
                contact = contact_phone.contact
                if not contact_phone.wa_chat_id:
                    contact_phone.wa_chat_id = chat_id
                    contact_phone.save(update_fields=["wa_chat_id"])

        conv, _ = Conversation.objects.select_for_update().get_or_create(
            instance=instance,
            wa_chat_id=chat_id,
            defaults={
                "organization_id": instance.organization_id,
                "kind": kind,
                "contact": contact,
                "title": (contact.display_name if contact else (sender.get("chatName") or chat_id)),
            },
        )
        if conv.contact_id is None and contact is not None:
            conv.contact = contact
        if avatar_url:
            conv.avatar_url = avatar_url
            if contact and contact.avatar_url != avatar_url:
                contact.avatar_url = avatar_url
                contact.save(update_fields=["avatar_url", "updated_at"])

        quoted_provider_id = msg_data.get("quoted_provider_id")
        quoted = (
            conv.messages.filter(provider_message_id=quoted_provider_id).first()
            if quoted_provider_id
            else None
        )
        msg, created = Message.objects.get_or_create(
            conversation=conv,
            provider_message_id=provider_id,
            defaults={
                "organization_id": instance.organization_id,
                "direction": Message.OUT if outgoing else Message.IN,
                "type": _map_type(msg_type),
                "text": text,
                "quoted": quoted,
                "payload": msg_data,
                "status": "sent" if outgoing else "received",
                "provider_timestamp": ts,
            },
        )
        if not created:
            return

        conv.is_archived = False
        preview = (text or f"[{msg.type}]")[:200]
        message_time = ts or msg.created_at
        if not conv.last_message_at or message_time >= conv.last_message_at:
            conv.last_message_at = message_time
            conv.last_message_preview = preview
        if not outgoing:
            conv.unread_count = (conv.unread_count or 0) + 1
        if kind == "private" and peer_name and sender.get("sender") == chat_id:
            conv.title = peer_name
            if (
                contact
                and not contact.created_by_id
                and contact.display_name == f"+{chat_id.split('@')[0]}"
            ):
                contact.display_name = peer_name
                contact.save(update_fields=["display_name", "updated_at"])
        conv.save(
            update_fields=[
                "last_message_at",
                "last_message_preview",
                "unread_count",
                "updated_at",
                "contact",
                "title",
                "avatar_url",
                "is_archived",
            ]
        )

        emit(
            organization_id=instance.organization_id,
            type="message.created",
            data={"conversation_id": conv.id, "message_id": msg.id},
            to_all=True,
        )
        emit(
            organization_id=instance.organization_id,
            type="conversation.updated",
            data={"conversation_id": conv.id},
            to_all=True,
        )


def _incoming_call(instance: WhatsAppInstance, body: dict[str, Any]) -> None:
    from hashlib import sha256
    from apps.conversations.models import Message, Conversation

    status = body.get("status")
    labels = {"pickUp": "Входящий звонок принят", "hungUp": "Пропущенный звонок", "hangUp": "Пропущенный звонок", "missed": "Пропущенный звонок", "declined": "Пропущенный звонок"}
    chat_id, call_id = body.get("from", ""), body.get("idMessage")
    if not call_id:
        return
    events = InboundWebhook.objects.filter(instance=instance, type_webhook="incomingCall", payload__idMessage=call_id)
    if status == "offer":
        # Terminal events may arrive before the offer. Revisit them once the peer is known.
        for event in events.exclude(payload__status="offer").order_by("received_at", "id"):
            _incoming_call(instance, event.payload)
        return
    if status not in labels:
        return
    own_id = body.get("instanceData", {}).get("wid")
    offer = events.filter(payload__status="offer").order_by("received_at", "id").first()
    if offer:
        chat_id = offer.payload.get("from", "")
    # Green API terminal events can carry our own wid in `from`.
    # Without the offer we cannot safely infer who called; retain the raw event.
    if not chat_id.endswith("@c.us") or chat_id == own_id:
        return
    provider_id = "call:" + sha256(str(call_id).encode()).hexdigest()[:40]
    call_status = "answered" if status == "pickUp" else "missed"
    with transaction.atomic():
        _incoming_message(instance, {
            "typeWebhook": "incomingMessageReceived", "idMessage": provider_id,
            "timestamp": body.get("timestamp"),
            "senderData": {"chatId": chat_id, "sender": chat_id},
            "messageData": {"typeMessage": "callMessage", "call_status": call_status,
                            "textMessageData": {"textMessage": labels[status]}},
        })
        msg = Message.objects.select_for_update().get(conversation__instance=instance, conversation__wa_chat_id=chat_id, provider_message_id=provider_id)
        # A delayed missed/declined event must not overwrite an answered call.
        if call_status == "answered" and msg.payload.get("call_status") != "answered":
            msg.text = labels[status]
            msg.payload = {**msg.payload, "call_status": "answered"}
            msg.save(update_fields=["text", "payload", "updated_at"])
            Conversation.objects.filter(pk=msg.conversation_id, last_message_at=msg.provider_timestamp).update(last_message_preview=msg.text)
            emit(organization_id=instance.organization_id, type="message.updated", data={"conversation_id": msg.conversation_id, "message_id": msg.id}, to_all=True)


def _outgoing_api_message(instance: WhatsAppInstance, body: dict[str, Any]) -> None:
    """Эхо нашей отправки — обновляем provider_message_id / статус."""
    from apps.conversations.models import Message

    provider_id = body.get("idMessage")
    chat_id = body.get("senderData", {}).get("chatId") or body.get("chatId")
    if not (provider_id and chat_id):
        return
    with transaction.atomic():
        msg = Message.objects.filter(
            organization_id=instance.organization_id,
            conversation__instance=instance,
            conversation__wa_chat_id=chat_id,
            provider_message_id=provider_id,
        ).first()
        if msg is None:
            return
        _bump_status(msg, "sent")


def _status(instance: WhatsAppInstance, body: dict[str, Any]) -> None:
    from apps.conversations.models import Message

    provider_id = body.get("idMessage")
    status = body.get("status")
    if not (provider_id and status):
        return
    with transaction.atomic():
        msg = Message.objects.select_for_update(of=("self",)).filter(
            organization_id=instance.organization_id,
            conversation__instance=instance,
            provider_message_id=provider_id,
            direction=Message.OUT,
        ).first()
        if msg is None:
            return
        _bump_status(msg, status, error=body.get("error") or body.get("reason"))


def _state_instance_changed(instance: WhatsAppInstance, body: dict[str, Any]) -> None:
    checked = (
        WhatsAppInstance.objects.filter(pk=instance.pk)
        .values_list("state_checked_at", flat=True)
        .first()
    )
    stamp = body.get("timestamp")
    if checked and stamp and datetime.fromtimestamp(int(stamp), tz=UTC) < checked:
        return
    state = body.get("stateInstance") or body.get("state") or ""
    WhatsAppInstance.objects.filter(pk=instance.pk).update(
        state=state, state_checked_at=timezone.now()
    )
    cache.set(f"whatsapp:state:{instance.pk}", state, 15)


def _bump_status(msg, new_status: str, *, error=None) -> None:
    ranks = {
        "pending": 0,
        "sending": 1,
        "sent": 2,
        "delivered": 3,
        "read": 4,
        "unknown": 0,
        "failed": 0,
    }
    if new_status not in {"sent", "delivered", "read", "failed"}:
        return
    bad_contact = new_status == "failed" and is_bad_contact_error(error)
    if new_status == "failed":
        if msg.status == "failed" and bad_contact:
            if (msg.payload or {}).get("send_error_code") != "recipient_not_registered":
                msg.payload = {
                    **(msg.payload or {}),
                    "send_error": "send_failed",
                    "send_error_code": "recipient_not_registered",
                }
                msg.save(update_fields=["payload", "updated_at"])
            return
        if msg.status in {"delivered", "read", "failed"}:
            return
    elif ranks[new_status] <= ranks.get(msg.status, 0):
        return
    msg.status = new_status
    update_fields = ["status", "updated_at"]
    if bad_contact:
        msg.payload = {
            **(msg.payload or {}),
            "send_error": "send_failed",
            "send_error_code": "recipient_not_registered",
        }
        update_fields.append("payload")
    msg.save(update_fields=update_fields)
    emit(
        organization_id=msg.organization_id,
        type="message.updated",
        data={"conversation_id": msg.conversation_id, "message_id": msg.id, "status": new_status},
        to_all=True,
    )


def _map_type(t: str) -> str:
    return {
        "callMessage": "call",
        "textMessage": "text",
        "extendedTextMessage": "text",
        "imageMessage": "image",
        "videoMessage": "video",
        "audioMessage": "audio",
        "documentMessage": "document",
        "locationMessage": "location",
        "contactMessage": "contact",
        "pollMessage": "poll",
    }.get(t, "unsupported")


_HANDLERS = {
    "incomingCall": _incoming_call,
    "incomingMessageReceived": _incoming_message,
    "outgoingMessageReceived": _incoming_message,  # обрабатываем как inbound-info
    "outgoingAPIMessageReceived": _outgoing_api_message,
    "outgoingMessageStatus": _status,
    "stateInstanceChanged": _state_instance_changed,
}
