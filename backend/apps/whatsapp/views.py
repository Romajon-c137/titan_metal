"""Webhook Green API — POST /api/v1/integrations/green-api/<slug>/webhook.

Всё что делает view: авторизация по токену, дедуп и сохранение в InboundWebhook.
Разбор события — в Celery (apps.whatsapp.tasks.process_inbound_webhook).
"""
from __future__ import annotations

import hashlib
import hmac
import json
import logging
from typing import Any

from django.db import IntegrityError, transaction
from django.utils.decorators import method_decorator
from django.views.decorators.csrf import csrf_exempt
from rest_framework.permissions import AllowAny
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from .config import get_credentials, get_wazzup_credentials
from .models import InboundWebhook, WhatsAppInstance

log = logging.getLogger(__name__)


@method_decorator(csrf_exempt, name="dispatch")
class GreenApiWebhookView(APIView):
    authentication_classes = ()
    permission_classes = (AllowAny,)

    def post(self, request: Request, slug: str) -> Response:
        instance = WhatsAppInstance.objects.filter(webhook_slug=slug, is_active=True).first()
        if instance is None:
            return Response({"detail": "not found"}, status=404)

        creds = get_credentials(instance.id_instance)
        if creds is None:
            log.warning("no credentials for instance %s", instance.id_instance)
            return Response({"detail": "misconfigured"}, status=500)

        # Токен либо в заголовке Authorization, либо в теле как webhookUrlToken.
        auth = request.headers.get("Authorization", "")
        if auth.startswith("Bearer "):
            auth = auth.split(" ", 1)[1]
        body: dict[str, Any] = request.data if isinstance(request.data, dict) else {}
        body_token = body.get("webhookUrlToken", "")
        if not (hmac.compare_digest(auth, creds.webhook_token) or hmac.compare_digest(body_token, creds.webhook_token)):
            return Response({"detail": "unauthorized"}, status=401)

        if body.get("instanceData", {}).get("idInstance") and str(body["instanceData"]["idInstance"]) != instance.id_instance:
            return Response({"detail": "instance mismatch"}, status=400)

        type_webhook = body.get("typeWebhook", "unknown")
        dedupe_key = _dedupe(body)

        try:
            with transaction.atomic():
                webhook = InboundWebhook.objects.create(
                    instance=instance,
                    type_webhook=type_webhook,
                    dedupe_key=dedupe_key,
                    payload=body,
                )
        except IntegrityError:
            return Response({"detail": "duplicate"}, status=200)

        from .tasks import process_inbound_webhook

        transaction.on_commit(lambda: process_inbound_webhook.delay(webhook.id))
        return Response(status=200)


@method_decorator(csrf_exempt, name="dispatch")
class WazzupWebhookView(APIView):
    authentication_classes = ()
    permission_classes = (AllowAny,)

    def post(self, request: Request, slug: str) -> Response:
        instance = WhatsAppInstance.objects.filter(
            webhook_slug=slug, provider=WhatsAppInstance.WAZZUP, is_active=True
        ).first()
        if instance is None:
            return Response({"detail": "not found"}, status=404)
        creds = get_wazzup_credentials(str(instance.wazzup_channel_id or ""))
        if creds is None:
            return Response({"detail": "misconfigured"}, status=500)
        # Wazzup may send its separately configured crmKey in Authorization.
        # It is not the User API key and cannot be verified with API credentials.
        # The unguessable per-instance UUID in this URL is the webhook secret.
        body: dict[str, Any] = request.data if isinstance(request.data, dict) else {}
        if body.get("test") is True:
            return Response(status=200)

        events = []
        events.extend(("message", item) for item in body.get("messages", []) if isinstance(item, dict))
        events.extend(("status", item) for item in body.get("statuses", []) if isinstance(item, dict))
        events.extend(("channel", item) for item in body.get("channelsUpdates", []) if isinstance(item, dict))
        created_ids = []
        for event_type, item in events:
            if item.get("channelId") and str(item["channelId"]) != str(instance.wazzup_channel_id):
                continue
            payload = {"wazzup_event": event_type, "data": item}
            try:
                with transaction.atomic():
                    webhook = InboundWebhook.objects.create(
                        instance=instance,
                        type_webhook=f"wazzup.{event_type}",
                        dedupe_key=_dedupe_wazzup(event_type, item),
                        payload=payload,
                    )
                    created_ids.append(webhook.id)
            except IntegrityError:
                continue
        from .tasks import process_inbound_webhook
        for webhook_id in created_ids:
            transaction.on_commit(lambda value=webhook_id: process_inbound_webhook.delay(value))
        return Response(status=200)


def _dedupe(body: dict[str, Any]) -> str:
    idm = body.get("idMessage") or body.get("body", {}).get("idMessage")
    status = body.get("status") or ""
    if idm:
        source = f"{body.get('typeWebhook', '')}:{idm}:{status}"
    else:
        source = json.dumps(body, sort_keys=True, ensure_ascii=False)
    return hashlib.sha256(source.encode("utf-8")).hexdigest()


def _dedupe_wazzup(event_type: str, item: dict[str, Any]) -> str:
    identity = item.get("messageId") or item.get("channelId") or ""
    version = item.get("status") or item.get("dateTime") or item.get("timestamp") or ""
    source = f"{event_type}:{identity}:{version}:{item.get('isEdited')}:{item.get('isDeleted')}"
    return hashlib.sha256(source.encode("utf-8")).hexdigest()
