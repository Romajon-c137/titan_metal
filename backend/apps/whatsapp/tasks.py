"""Celery-задачи: обработка webhook и отправка сообщений/OTP."""

from __future__ import annotations

import logging
import subprocess
from datetime import timedelta
from pathlib import Path

from celery import shared_task
from django.conf import settings
from django.core.cache import cache
from django.db import transaction
from django.utils import timezone

from .client import GreenApiClient, GreenApiError
from .config import get_credentials, get_wazzup_credentials
from .handlers import dispatch, is_bad_contact_error
from .models import InboundWebhook, WhatsAppInstance
from .wazzup import WazzupClient, WazzupError

log = logging.getLogger(__name__)

ProviderError = (GreenApiError, WazzupError)


def _provider_client(instance: WhatsAppInstance):
    if instance.provider == WhatsAppInstance.WAZZUP:
        creds = get_wazzup_credentials(str(instance.wazzup_channel_id or ""))
        return WazzupClient(creds) if creds else None
    creds = get_credentials(instance.id_instance)
    return GreenApiClient(creds=creds) if creds else None


def _connection_state(instance, client):
    key = f"whatsapp:state:{instance.pk}"
    state = cache.get(key)
    if state is None:
        state = client.get_state_instance().get("stateInstance", "unknown")
        cache.set(key, state, 15)
        WhatsAppInstance.objects.filter(pk=instance.pk).update(
            state=state, state_checked_at=timezone.now()
        )
    return state


@shared_task(name="whatsapp.refresh_states")
def refresh_states() -> None:
    for instance in WhatsAppInstance.objects.filter(is_active=True):
        client = _provider_client(instance)
        if not client:
            continue
        try:
            _connection_state(instance, client)
        except ProviderError:
            log.warning("WhatsApp connection state could not be checked")


@shared_task(name="whatsapp.recover_inbound")
def recover_inbound() -> None:
    # Recover persisted events if enqueueing failed or the broker lost a task.
    pending = (
        InboundWebhook.objects.filter(
            status=InboundWebhook.PENDING,
            attempts__lt=5,
            received_at__lt=timezone.now() - timedelta(minutes=1),
        )
        .order_by("received_at")
        .values_list("id", flat=True)[:100]
    )
    for webhook_id in pending:
        process_inbound_webhook.delay(webhook_id)


@shared_task(name="whatsapp.recover_outbound")
def recover_outbound() -> None:
    """Re-enqueue messages left pending when publishing to the broker failed."""
    from apps.conversations.models import Message

    stale = list(
        Message.objects.select_related("conversation")
        .filter(
            direction=Message.OUT,
            status="pending",
            updated_at__lt=timezone.now() - timedelta(minutes=1),
        )
        .order_by("updated_at")[:100]
    )
    media_root = Path(settings.MEDIA_ROOT).resolve()
    for msg in stale:
        payload = msg.payload or {}
        try:
            if payload.get("forward_provider_id") or msg.type in {"contact", "poll"}:
                send_structured_task.delay(msg.id)
            elif msg.type == "text":
                send_message_task.delay(msg.id)
            elif msg.type == "location":
                send_location_task.delay(msg.id)
            else:
                local = str(payload.get("local_media_url", ""))
                expected_prefix = f"/media/chats/{msg.conversation_id}/"
                file_path = (
                    media_root
                    / "chats"
                    / str(msg.conversation_id)
                    / local.rsplit("/", 1)[-1]
                ).resolve()
                if (
                    local.startswith(expected_prefix)
                    and file_path.is_relative_to(media_root)
                    and file_path.is_file()
                ):
                    send_file_task.delay(msg.id, str(file_path))
                else:
                    log.error("Pending message %s has no recoverable media file", msg.id)
        except Exception:
            log.exception("Could not recover pending WhatsApp message %s", msg.id)


def _ready_to_send(task, msg, client):
    try:
        expected = "active" if msg.conversation.instance.provider == WhatsAppInstance.WAZZUP else "authorized"
        if _connection_state(msg.conversation.instance, client) == expected:
            return True
        _handle_error(
            task, msg, GreenApiError("WhatsApp is not connected", body={"code": "not_authorized"})
        )
    except ProviderError as exc:
        # State reads have no send side effect and can safely be retried.
        _handle_error(
            task,
            msg,
            GreenApiError(
                "Connection check failed",
                retryable=bool(exc.retryable or exc.ambiguous),
                status_code=exc.status_code,
            ),
        )
    return False


@shared_task(name="whatsapp.message_action")
def message_action_task(message_id: int, operation_id: str) -> None:
    from apps.conversations.models import Message

    with transaction.atomic():
        msg = (
            Message.objects.select_for_update(of=("self",))
            .select_related("conversation__instance")
            .filter(pk=message_id)
            .first()
        )
        if msg is None:
            return
        action = dict((msg.payload or {}).get("message_action", {}))
        if action.get("id") != operation_id or action.get("state") != "pending":
            return
        action["state"] = "processing"
        msg.payload = {**msg.payload, "message_action": action}
        msg.save(update_fields=["payload", "updated_at"])
    client = _provider_client(msg.conversation.instance)
    state = "failed"
    try:
        if client:
            if action["kind"] == "edit":
                client.edit_message(
                    chat_id=msg.conversation.wa_chat_id,
                    message_id=msg.provider_message_id,
                    text=action["text"],
                )
            else:
                client.delete_message(
                    chat_id=msg.conversation.wa_chat_id, message_id=msg.provider_message_id
                )
            state = "accepted"
    except ProviderError as exc:
        state = "unknown" if exc.ambiguous else "failed"
    with transaction.atomic():
        current = Message.objects.select_for_update().get(pk=message_id)
        latest = dict((current.payload or {}).get("message_action", {}))
        if latest.get("id") != operation_id:
            return
        if latest.get("state") == "confirmed":
            return
        latest["state"] = state
        current.payload = {**current.payload, "message_action": latest}
        current.save(update_fields=["payload", "updated_at"])


@shared_task(
    name="whatsapp.send_otp",
    bind=True,
    autoretry_for=(Exception,),
    max_retries=3,
    default_retry_delay=15,
)
def send_otp(self, *, phone: str, code: str, purpose: str) -> None:
    from django.conf import settings

    id_instance = settings.GREEN_API_OTP_INSTANCE
    creds = get_credentials(id_instance)
    if not creds:
        log.warning("send_otp: no creds for instance %s", id_instance)
        return
    chat_id = f"{phone.lstrip('+')}@c.us"
    text = f"Код для входа в Custom Messenger: {code}. Никому не сообщайте его."
    GreenApiClient(creds=creds).send_message(chat_id=chat_id, message=text)


@shared_task(
    name="whatsapp.process_inbound_webhook", bind=True, max_retries=5, default_retry_delay=10
)
def process_inbound_webhook(self, webhook_id: int) -> None:
    failure = None
    with transaction.atomic():
        webhook = (
            InboundWebhook.objects.select_for_update(skip_locked=True)
            .filter(pk=webhook_id, status=InboundWebhook.PENDING)
            .first()
        )
        if webhook is None:
            return
        try:
            with transaction.atomic():
                result = dispatch(webhook)
        except Exception as exc:  # noqa: BLE001
            webhook.attempts += 1
            webhook.last_error = f"{type(exc).__name__}: {exc}"[:2000]
            webhook.status = (
                InboundWebhook.FAILED if webhook.attempts >= 5 else InboundWebhook.PENDING
            )
            webhook.save(update_fields=["attempts", "last_error", "status"])
            failure = exc if webhook.attempts < 5 else None
        else:
            webhook.status = result
            webhook.processed_at = timezone.now()
            webhook.save(update_fields=["status", "processed_at"])
    if failure is not None:
        raise self.retry(exc=failure)


@transaction.atomic
def _prepare_send(message_id: int):
    from apps.conversations.models import Message

    msg = (
        Message.objects.select_for_update(of=("self",))
        .select_related("conversation__instance", "quoted")
        .filter(pk=message_id)
        .first()
    )
    if (
        msg is None
        or msg.direction != Message.OUT
        or msg.status != "pending"
        or msg.provider_message_id
    ):
        return None, None
    client = _provider_client(msg.conversation.instance)
    if not client:
        msg.status = "failed"
        msg.save(update_fields=["status", "updated_at"])
        return None, None
    msg.status = "sending"
    msg.save(update_fields=["status", "updated_at"])
    return msg, client


def _finalize(msg, pid: str) -> None:
    if not pid:
        msg.status = "unknown"
        msg.save(update_fields=["status", "updated_at"])
        return
    from apps.conversations.models import Conversation, Message

    with transaction.atomic():
        Conversation.objects.select_for_update().get(pk=msg.conversation_id)
        current = Message.objects.select_for_update().get(pk=msg.pk)
        echo = (
            Message.objects.select_for_update()
            .filter(conversation_id=current.conversation_id, provider_message_id=pid)
            .exclude(pk=current.pk)
            .first()
        )
        if echo is not None:
            from .handlers import _bump_status

            current.provider_timestamp = echo.provider_timestamp or current.provider_timestamp
            _bump_status(current, echo.status)
            Message.objects.filter(quoted=echo).update(quoted=current)
            echo.delete()
        current.provider_message_id = pid
        if current.status not in {"sent", "delivered", "read", "failed"}:
            current.status = "sending"
        current.save(
            update_fields=["provider_message_id", "provider_timestamp", "status", "updated_at"]
        )
        # A receipt can arrive before the send HTTP response gives us its ID.
        from .handlers import _outgoing_api_message, _status, dispatch

        green_events = InboundWebhook.objects.filter(
            instance_id=current.conversation.instance_id,
            payload__idMessage=pid,
            type_webhook__in=["outgoingAPIMessageReceived", "outgoingMessageStatus"],
        )
        wazzup_events = InboundWebhook.objects.filter(
            instance_id=current.conversation.instance_id,
            payload__data__messageId=pid,
            type_webhook__in=["wazzup.message", "wazzup.status"],
        )
        for event in (green_events | wazzup_events).order_by("received_at"):
            if event.type_webhook.startswith("wazzup."):
                dispatch(event)
                continue
            if event.type_webhook == "outgoingMessageStatus":
                _status(event.instance, event.payload)
            else:
                _outgoing_api_message(event.instance, event.payload)


@shared_task(name="whatsapp.send_structured", bind=True, max_retries=3, default_retry_delay=5)
def send_structured_task(self, message_id: int) -> None:
    msg, client = _prepare_send(message_id)
    if not msg:
        return
    if not _ready_to_send(self, msg, client):
        return
    payload = msg.payload or {}
    try:
        if msg.conversation.instance.provider == WhatsAppInstance.WAZZUP:
            if msg.type == "poll":
                options = "\n".join(f"• {option}" for option in payload.get("poll_options", []))
                text = f"{msg.text}\n{options}".strip()
            else:
                text = msg.text or "Контакт"
            pid = client.send_message(
                chat_id=msg.conversation.wa_chat_id,
                message=text,
                crm_message_id=str(msg.client_message_id),
            )
        elif payload.get("forward_provider_id"):
            pid = client.forward_message(
                chat_id=msg.conversation.wa_chat_id,
                source_chat=payload["forward_chat_id"],
                message_id=payload["forward_provider_id"],
            )
        elif msg.type == "contact":
            pid = client.send_contact(
                chat_id=msg.conversation.wa_chat_id, contact=payload["contact"]
            )
        else:
            pid = client.send_poll(
                chat_id=msg.conversation.wa_chat_id,
                question=msg.text,
                options=payload["poll_options"],
                multiple=payload["multiple_answers"],
            )
    except ProviderError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)


def _handle_error(self, msg, exc):
    recipient_not_registered = is_bad_contact_error(getattr(exc, "body", None))
    msg.payload = {
        **(msg.payload or {}),
        "send_error": "not_authorized"
        if isinstance(exc.body, dict) and exc.body.get("code") == "not_authorized"
        else "outcome_unknown"
        if exc.ambiguous
        else "send_failed",
        **(
            {"send_error_code": "recipient_not_registered"}
            if recipient_not_registered
            else {}
        ),
    }
    if exc.retryable:
        if self.request.retries >= self.max_retries:
            msg.status = "failed"
            msg.save(update_fields=["status", "payload", "updated_at"])
            return
        msg.status = "pending"
        msg.save(update_fields=["status", "payload", "updated_at"])
        raise self.retry(exc=exc)
    if exc.ambiguous:
        msg.status = "unknown"
    else:
        msg.status = "failed"
    msg.save(update_fields=["status", "payload", "updated_at"])


@shared_task(name="whatsapp.send_message", bind=True, max_retries=3, default_retry_delay=5)
def send_message_task(self, message_id: int) -> None:
    msg, client = _prepare_send(message_id)
    if not msg:
        return
    if not _ready_to_send(self, msg, client):
        return
    try:
        kwargs = {
            "chat_id": msg.conversation.wa_chat_id,
            "message": msg.text,
            "quoted_message_id": msg.quoted.provider_message_id if msg.quoted_id else None,
        }
        if msg.conversation.instance.provider == WhatsAppInstance.WAZZUP:
            kwargs["crm_message_id"] = str(msg.client_message_id)
        pid = client.send_message(**kwargs)
    except ProviderError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)


@shared_task(name="whatsapp.send_location", bind=True, max_retries=3, default_retry_delay=5)
def send_location_task(self, message_id: int) -> None:
    msg, client = _prepare_send(message_id)
    if not msg:
        return
    if not _ready_to_send(self, msg, client):
        return
    p = msg.payload or {}
    try:
        if msg.conversation.instance.provider == WhatsAppInstance.WAZZUP:
            latitude, longitude = float(p.get("latitude", 0)), float(p.get("longitude", 0))
            label = p.get("location_name") or "Геолокация"
            pid = client.send_message(
                chat_id=msg.conversation.wa_chat_id,
                message=f"{label}: https://maps.google.com/?q={latitude},{longitude}",
                crm_message_id=str(msg.client_message_id),
            )
        else:
            pid = client.send_location(
                chat_id=msg.conversation.wa_chat_id,
                latitude=float(p.get("latitude", 0)),
                longitude=float(p.get("longitude", 0)),
                name=p.get("location_name", ""),
            )
    except ProviderError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)


@shared_task(name="whatsapp.send_file", bind=True, max_retries=3, default_retry_delay=5)
def send_file_task(self, message_id: int, file_path: str) -> None:
    msg, client = _prepare_send(message_id)
    if not msg:
        return
    if not _ready_to_send(self, msg, client):
        return
    p = msg.payload or {}
    file_name = p.get("file_name", "")
    if msg.type == "voice":
        # Browsers commonly record Opus inside WebM even when the uploaded file
        # is named .ogg. WhatsApp recognises a push-to-talk message only when it
        # receives a real Ogg/Opus stream, so always remux/transcode voice notes.
        source = Path(file_path)
        converted_path = source.with_name(f"{source.stem}_ptt.ogg")
        converted = str(converted_path)
        try:
            subprocess.run(  # noqa: S603 — generated file paths, no shell
                [
                    "/usr/bin/ffmpeg",
                    "-nostdin",
                    "-y",
                    "-i",
                    file_path,
                    "-vn",
                    "-c:a",
                    "libopus",
                    "-b:a",
                    "64k",
                    "-application",
                    "voip",
                    "-f",
                    "ogg",
                    converted,
                ],
                check=True,
                timeout=45,
                capture_output=True,
            )
            file_path = converted
            file_name = "voice.ogg"
            relative = converted_path.resolve().relative_to(Path(settings.MEDIA_ROOT).resolve())
            msg.payload = {
                **p,
                "local_media_url": f"/media/{relative.as_posix()}",
                "file_name": file_name,
                "mime_type": "audio/ogg; codecs=opus",
                "size_bytes": converted_path.stat().st_size,
            }
            msg.save(update_fields=["payload", "updated_at"])
            p = msg.payload
        except (OSError, subprocess.SubprocessError):
            msg.status = "failed"
            msg.save(update_fields=["status", "updated_at"])
            return
    try:
        if msg.conversation.instance.provider == WhatsAppInstance.WAZZUP:
            from .media import build_wazzup_media_url

            pid = client.send_file_by_url(
                chat_id=msg.conversation.wa_chat_id,
                content_uri=build_wazzup_media_url(msg),
                crm_message_id=str(msg.client_message_id),
            )
        else:
            pid = client.send_file_by_upload(
                chat_id=msg.conversation.wa_chat_id,
                file_path=file_path,
                file_name=file_name,
                caption=msg.text or "",
            )
    except ProviderError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)
