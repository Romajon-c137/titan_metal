"""WhatsAppInstance + сырой журнал входящих webhook."""
from __future__ import annotations

import uuid

from django.db import models


class WhatsAppInstance(models.Model):
    GREEN_API = "green_api"
    WAZZUP = "wazzup"
    PROVIDER_CHOICES = ((GREEN_API, "Green API"), (WAZZUP, "Wazzup"))

    organization = models.ForeignKey("accounts.Organization", on_delete=models.CASCADE, related_name="whatsapp_instances")
    id_instance = models.CharField(max_length=32, unique=True)
    provider = models.CharField(max_length=16, choices=PROVIDER_CHOICES, default=GREEN_API)
    wazzup_channel_id = models.UUIDField(null=True, blank=True, unique=True)
    api_url = models.CharField(max_length=200)
    media_url = models.CharField(max_length=200, blank=True)
    webhook_slug = models.UUIDField(default=uuid.uuid4, unique=True)
    state = models.CharField(max_length=32, blank=True)
    state_checked_at = models.DateTimeField(null=True, blank=True)
    is_active = models.BooleanField(default=True)

    class Meta:
        db_table = "whatsapp_instance"

    def __str__(self) -> str:  # pragma: no cover
        return self.id_instance


class InboundWebhook(models.Model):
    PENDING = "pending"
    PROCESSED = "processed"
    IGNORED = "ignored"
    FAILED = "failed"
    STATUS_CHOICES = (
        (PENDING, "pending"), (PROCESSED, "processed"),
        (IGNORED, "ignored"), (FAILED, "failed"),
    )

    instance = models.ForeignKey(WhatsAppInstance, on_delete=models.CASCADE, related_name="webhooks")
    type_webhook = models.CharField(max_length=48)
    dedupe_key = models.CharField(max_length=64)
    payload = models.JSONField()
    status = models.CharField(max_length=16, choices=STATUS_CHOICES, default=PENDING)
    attempts = models.SmallIntegerField(default=0)
    last_error = models.TextField(blank=True)
    received_at = models.DateTimeField(auto_now_add=True)
    processed_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "whatsapp_inbound_webhook"
        constraints = [
            models.UniqueConstraint(fields=["instance", "dedupe_key"], name="webhook_instance_dedupe_unique"),
        ]
        indexes = [
            models.Index(fields=["status", "received_at"], name="webhook_status_received_idx"),
        ]
