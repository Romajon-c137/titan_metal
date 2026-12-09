"""Абстрактные базовые модели для доменных приложений."""
from __future__ import annotations

from django.db import models


class TimestampedModel(models.Model):
    """created_at / updated_at для всех бизнес-таблиц."""

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        abstract = True


class OrgScopedModel(TimestampedModel):
    """Мультиарендность: каждая доменная строка привязана к организации (ADR-0004)."""

    organization = models.ForeignKey(
        "accounts.Organization",
        on_delete=models.PROTECT,
        related_name="+",
        editable=False,
    )

    class Meta:
        abstract = True


class OrganizationCounter(models.Model):
    """Монотонные счётчики (номер заказа, seq событий). Только через `counters.next_value`."""

    ORDER_NUMBER = "order_number"
    EVENT_SEQ = "event_seq"

    organization = models.ForeignKey("accounts.Organization", on_delete=models.CASCADE)
    key = models.CharField(max_length=32)
    value = models.BigIntegerField(default=0)

    class Meta:
        db_table = "core_organization_counter"
        constraints = [
            models.UniqueConstraint(
                fields=["organization", "key"],
                name="organization_counter_unique",
            ),
        ]

    def __str__(self) -> str:  # pragma: no cover
        return f"{self.organization_id}/{self.key}={self.value}"


class IdempotencyRecord(models.Model):
    """Кэш идемпотентных ответов (04-api-conventions §4.3)."""

    IN_PROGRESS = "in_progress"
    COMPLETED = "completed"
    STATE_CHOICES = ((IN_PROGRESS, "in_progress"), (COMPLETED, "completed"))

    user = models.ForeignKey("accounts.User", on_delete=models.CASCADE)
    key = models.CharField(max_length=64)
    method = models.CharField(max_length=8)
    path = models.CharField(max_length=255)
    request_hash = models.CharField(max_length=64)
    state = models.CharField(max_length=16, choices=STATE_CHOICES, default=IN_PROGRESS)
    response_status = models.SmallIntegerField(null=True, blank=True)
    response_body = models.JSONField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    expires_at = models.DateTimeField()

    class Meta:
        db_table = "core_idempotency"
        constraints = [
            models.UniqueConstraint(fields=["user", "key"], name="idempotency_user_key_unique"),
        ]
        indexes = [models.Index(fields=["expires_at"], name="idempotency_expires_idx")]


class AssistantMonthlyUsage(models.Model):
    """Deployment-wide assistant budget, stored in nanodollars."""

    month = models.DateField(primary_key=True)
    spent = models.PositiveBigIntegerField(default=0)
    reserved = models.PositiveBigIntegerField(default=0)
    requests = models.PositiveIntegerField(default=0)


class AssistantChat(models.Model):
    user = models.OneToOneField("accounts.User", on_delete=models.CASCADE, primary_key=True)
    revision = models.PositiveBigIntegerField(default=0)
    messages = models.JSONField(default=list)
