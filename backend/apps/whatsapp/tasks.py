"""Celery-задачи: обработка webhook и отправка сообщений/OTP."""

from __future__ import annotations

import logging
import subprocess
from datetime import timedelta
from pathlib import Path

from celery import shared_task
from django.core.cache import cache
from django.db import transaction
from django.utils import timezone

from .client import GreenApiClient, GreenApiError
from .config import get_credentials
from .handlers import dispatch
from .models import InboundWebhook, WhatsAppInstance

log = logging.getLogger(__name__)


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
        creds = get_credentials(instance.id_instance)
        if not creds:
            continue
        try:
            _connection_state(instance, GreenApiClient(creds=creds))
        except GreenApiError:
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


def _ready_to_send(task, msg, client):
    try:
        if _connection_state(msg.conversation.instance, client) == "authorized":
            return True
        _handle_error(
            task, msg, GreenApiError("WhatsApp is not connected", body={"code": "not_authorized"})
        )
    except GreenApiError as exc:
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
    creds = get_credentials(msg.conversation.instance.id_instance)
    state = "failed"
    try:
        if creds:
            client = GreenApiClient(creds=creds)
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
    except GreenApiError as exc:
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
    creds = get_credentials(msg.conversation.instance.id_instance)
    if not creds:
        msg.status = "failed"
        msg.save(update_fields=["status", "updated_at"])
        return None, None
    msg.status = "sending"
    msg.save(update_fields=["status", "updated_at"])
    return msg, GreenApiClient(creds=creds)


def _finalize(msg, pid: str) -> None:
    if not pid:
        msg.status = "unknown"
        msg.save(update_fields=["status", "updated_at"])
        return
    from apps.conversations.models import Message

    with transaction.atomic():
        current = Message.objects.select_for_update().get(pk=msg.pk)
        current.provider_message_id = pid
        if current.status not in {"sent", "delivered", "read", "failed"}:
            current.status = "sending"
        current.save(update_fields=["provider_message_id", "status", "updated_at"])
        # A receipt can arrive before the send HTTP response gives us its ID.
        from .handlers import _outgoing_api_message, _status

        for event in InboundWebhook.objects.filter(
            instance_id=current.conversation.instance_id,
            payload__idMessage=pid,
            type_webhook__in=["outgoingAPIMessageReceived", "outgoingMessageStatus"],
        ).order_by("received_at"):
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
        if payload.get("forward_provider_id"):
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
    except GreenApiError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)


def _handle_error(self, msg, exc: GreenApiError):
    msg.payload = {
        **(msg.payload or {}),
        "send_error": "not_authorized"
        if isinstance(exc.body, dict) and exc.body.get("code") == "not_authorized"
        else "outcome_unknown"
        if exc.ambiguous
        else "send_failed",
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
        pid = client.send_message(
            chat_id=msg.conversation.wa_chat_id,
            message=msg.text,
            quoted_message_id=msg.quoted.provider_message_id if msg.quoted_id else None,
        )
    except GreenApiError as exc:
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
        pid = client.send_location(
            chat_id=msg.conversation.wa_chat_id,
            latitude=float(p.get("latitude", 0)),
            longitude=float(p.get("longitude", 0)),
            name=p.get("location_name", ""),
        )
    except GreenApiError as exc:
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
    if msg.type == "voice" and Path(file_path).suffix.lower() != ".ogg":
        converted = str(Path(file_path).with_suffix(".ogg"))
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
                    converted,
                ],
                check=True,
                timeout=45,
                capture_output=True,
            )
            file_path = converted
            file_name = "voice.ogg"
        except (OSError, subprocess.SubprocessError):
            msg.status = "failed"
            msg.save(update_fields=["status", "updated_at"])
            return
    try:
        pid = client.send_file_by_upload(
            chat_id=msg.conversation.wa_chat_id,
            file_path=file_path,
            file_name=file_name,
            caption=msg.text or "",
        )
    except GreenApiError as exc:
        return _handle_error(self, msg, exc)
    _finalize(msg, pid)
