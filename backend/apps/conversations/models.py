"""Conversation, Message, Attachment (02-domain-model, фаза 6)."""

from __future__ import annotations

from django.db import models

from apps.core.models import TimestampedModel


class Conversation(TimestampedModel):
    organization = models.ForeignKey(
        "accounts.Organization", on_delete=models.CASCADE, related_name="conversations"
    )
    instance = models.ForeignKey(
        "whatsapp.WhatsAppInstance", on_delete=models.PROTECT, related_name="conversations"
    )
    wa_chat_id = models.CharField(max_length=64)
    kind = models.CharField(max_length=8, default="private")
    contact = models.ForeignKey(
        "contacts.Contact",
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="conversations",
    )
    title = models.CharField(max_length=120, blank=True)
    avatar_url = models.TextField(blank=True, default="")
    last_message_at = models.DateTimeField(null=True, blank=True)
    last_message_preview = models.CharField(max_length=200, blank=True)
    unread_count = models.IntegerField(default=0)
    is_archived = models.BooleanField(default=False)
    history_synced_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "conversations_conversation"
        constraints = [
            models.UniqueConstraint(
                fields=["instance", "wa_chat_id"], name="conversation_instance_chat_unique"
            ),
        ]
        indexes = [
            models.Index(
                fields=["organization", "is_archived", "-last_message_at"],
                name="conv_org_archived_last_idx",
            ),
        ]

    def __str__(self) -> str:  # pragma: no cover
        return f"{self.title or self.wa_chat_id}"


class Message(TimestampedModel):
    IN, OUT = "in", "out"
    DIRECTION_CHOICES = ((IN, "incoming"), (OUT, "outgoing"))

    organization = models.ForeignKey(
        "accounts.Organization", on_delete=models.CASCADE, related_name="messages"
    )
    conversation = models.ForeignKey(
        Conversation, on_delete=models.PROTECT, related_name="messages"
    )
    direction = models.CharField(max_length=3, choices=DIRECTION_CHOICES)
    provider_message_id = models.CharField(max_length=64, null=True, blank=True)
    client_message_id = models.UUIDField(null=True, blank=True)
    sender_user = models.ForeignKey(
        "accounts.User", on_delete=models.SET_NULL, null=True, blank=True, related_name="+"
    )
    type = models.CharField(max_length=16, default="text")
    text = models.TextField(blank=True)
    quoted = models.ForeignKey(
        "self", on_delete=models.SET_NULL, null=True, blank=True, related_name="quoted_by"
    )
    payload = models.JSONField(default=dict, blank=True)
    status = models.CharField(max_length=12, default="received")
    provider_timestamp = models.DateTimeField(null=True, blank=True)
    edited_at = models.DateTimeField(null=True, blank=True)
    deleted_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "conversations_message"
        constraints = [
            models.UniqueConstraint(
                fields=["conversation", "provider_message_id"],
                condition=models.Q(provider_message_id__isnull=False),
                name="message_conv_provider_unique",
            ),
            models.UniqueConstraint(
                fields=["organization", "client_message_id"],
                condition=models.Q(client_message_id__isnull=False),
                name="message_org_client_id_unique",
            ),
        ]
        indexes = [
            models.Index(
                fields=["conversation", "-provider_timestamp", "-id"], name="message_conv_ts_idx"
            ),
        ]


class Attachment(TimestampedModel):
    message = models.ForeignKey(Message, on_delete=models.CASCADE, related_name="attachments")
    kind = models.CharField(max_length=16, blank=True)
    mime_type = models.CharField(max_length=100, blank=True)
    size_bytes = models.BigIntegerField(null=True, blank=True)
    file_name = models.CharField(max_length=255, blank=True)
    storage_key = models.CharField(max_length=255, blank=True)
    provider_url = models.TextField(blank=True)
    duration_ms = models.IntegerField(null=True, blank=True)
    state = models.CharField(max_length=16, default="pending")

    class Meta:
        db_table = "conversations_attachment"
