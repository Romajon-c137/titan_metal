"""Order, OrderTransition, OrderRequest. См. docs/architecture/02-domain-model.md."""
from __future__ import annotations

from django.db import models

from apps.core.models import TimestampedModel
from apps.accounts.enums import MasterGroup

from .enums import OrderAction, OrderStatus, RequestKind, RequestStatus


class Order(TimestampedModel):
    organization = models.ForeignKey("accounts.Organization", on_delete=models.PROTECT, related_name="orders")
    number = models.BigIntegerField(editable=False)
    work_group = models.CharField(
        max_length=16, choices=MasterGroup.choices, default=MasterGroup.PRIMARY
    )
    title = models.CharField(max_length=120)
    description = models.TextField(blank=True)
    length_meters = models.DecimalField(max_digits=10, decimal_places=2, null=True, blank=True)
    district = models.ForeignKey("districts.District", on_delete=models.PROTECT, related_name="+")
    address = models.CharField(max_length=300, blank=True, default="")
    contact = models.ForeignKey("contacts.Contact", on_delete=models.PROTECT, related_name="+")
    # FK conversation появится в фазе 6 (ADR-0015); пока храним id без FK.
    conversation_id = models.BigIntegerField(null=True, blank=True)

    status = models.CharField(max_length=16, choices=OrderStatus.choices, default=OrderStatus.NEW)
    assignee = models.ForeignKey(
        "accounts.User", on_delete=models.PROTECT, null=True, blank=True, related_name="assigned_orders"
    )
    created_by = models.ForeignKey("accounts.User", on_delete=models.PROTECT, related_name="+")

    version = models.PositiveIntegerField(default=1)
    is_extra = models.BooleanField(default=False)
    last_return_reason = models.CharField(max_length=500, blank=True)

    # ADR-0018 — деньги.
    final_amount = models.PositiveIntegerField(null=True, blank=True)
    total_amount = models.PositiveIntegerField(default=0)
    advance_amount = models.PositiveIntegerField(default=0)
    employee_amount = models.PositiveIntegerField(default=0)

    taken_at = models.DateTimeField(null=True, blank=True)
    submitted_at = models.DateTimeField(null=True, blank=True)
    completed_at = models.DateTimeField(null=True, blank=True)
    cancelled_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "orders_order"
        constraints = [
            models.UniqueConstraint(fields=["organization", "number"], name="order_number_unique_per_org"),
            models.UniqueConstraint(
                fields=["assignee"],
                condition=models.Q(status="in_progress", is_extra=False),
                name="one_primary_order_per_assignee",
            ),
            models.CheckConstraint(
                check=models.Q(status="new") & models.Q(assignee__isnull=True)
                | ~models.Q(status="new"),
                name="order_new_has_no_assignee",
            ),
            models.CheckConstraint(
                check=(~models.Q(status__in=["in_progress", "review", "completed"]))
                | models.Q(assignee__isnull=False),
                name="order_active_has_assignee",
            ),
            models.CheckConstraint(
                check=~models.Q(status="new") | models.Q(is_extra=False),
                name="order_new_is_not_extra",
            ),
            models.CheckConstraint(
                check=models.Q(total_amount__gte=0)
                & models.Q(advance_amount__gte=0)
                & models.Q(employee_amount__gte=0),
                name="order_amounts_non_negative",
            ),
        ]
        indexes = [
            models.Index(fields=["organization", "status", "-created_at", "-id"], name="order_org_status_created_idx"),
            models.Index(fields=["organization", "assignee", "status"], name="order_org_assignee_status_idx"),
            models.Index(fields=["organization", "district", "status"], name="order_org_district_status_idx"),
        ]

    def __str__(self) -> str:  # pragma: no cover
        return f"#{self.number} {self.title}"


class OrderTransition(models.Model):
    """Неизменяемый журнал переходов."""

    organization = models.ForeignKey("accounts.Organization", on_delete=models.PROTECT, related_name="+")
    order = models.ForeignKey(Order, on_delete=models.PROTECT, related_name="transitions")
    action = models.CharField(max_length=16, choices=OrderAction.choices)
    from_status = models.CharField(max_length=16, choices=OrderStatus.choices, blank=True, null=True)
    to_status = models.CharField(max_length=16, choices=OrderStatus.choices)
    actor = models.ForeignKey("accounts.User", on_delete=models.PROTECT, related_name="+")
    comment = models.CharField(max_length=500, blank=True)
    changes = models.JSONField(null=True, blank=True)
    request = models.ForeignKey(
        "orders.OrderRequest", on_delete=models.SET_NULL, null=True, blank=True, related_name="transitions"
    )
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "orders_transition"
        indexes = [models.Index(fields=["order", "created_at"], name="transition_order_created_idx")]

    def save(self, *args, **kwargs) -> None:  # noqa: D401
        if self.pk:
            raise RuntimeError("OrderTransition is append-only")
        super().save(*args, **kwargs)

    def delete(self, *args, **kwargs) -> None:  # noqa: D401
        raise RuntimeError("OrderTransition is append-only")


class OrderRequest(TimestampedModel):
    """Раздел «Запросы» (ADR-0014)."""

    organization = models.ForeignKey("accounts.Organization", on_delete=models.PROTECT, related_name="+")
    order = models.ForeignKey(Order, on_delete=models.PROTECT, related_name="requests")
    kind = models.CharField(max_length=16, choices=RequestKind.choices)
    status = models.CharField(max_length=16, choices=RequestStatus.choices, default=RequestStatus.PENDING)
    author = models.ForeignKey("accounts.User", on_delete=models.PROTECT, related_name="+")
    comment = models.CharField(max_length=1000)
    changes = models.JSONField(null=True, blank=True)
    resolved_by = models.ForeignKey(
        "accounts.User", on_delete=models.PROTECT, null=True, blank=True, related_name="+"
    )
    resolution_comment = models.CharField(max_length=500, blank=True)
    resolved_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "orders_request"
        constraints = [
            models.UniqueConstraint(
                fields=["order", "kind", "author"],
                condition=models.Q(status="pending"),
                name="one_pending_request_per_kind_author",
            ),
            models.CheckConstraint(
                check=(models.Q(kind="change") & models.Q(changes__isnull=False))
                | (~models.Q(kind="change") & models.Q(changes__isnull=True)),
                name="request_changes_only_for_change",
            ),
        ]
        indexes = [
            models.Index(fields=["organization", "status", "-created_at", "-id"], name="request_org_status_created_idx"),
            models.Index(fields=["author", "status"], name="request_author_status_idx"),
            models.Index(fields=["order", "status"], name="request_order_status_idx"),
        ]

from .models_attachments import OrderAttachment  # noqa: E402,F401  (register model)
