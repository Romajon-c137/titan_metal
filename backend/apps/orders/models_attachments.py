"""OrderAttachment — фото к заказу и фото-отчёт при завершении."""
from __future__ import annotations

from django.db import models


def _upload_path(instance: "OrderAttachment", filename: str) -> str:
    return f"orders/{instance.order_id}/{instance.kind}/{filename}"


class OrderAttachment(models.Model):
    PHOTO = "photo"
    REPORT = "report"
    KIND_CHOICES = ((PHOTO, "photo"), (REPORT, "report"))

    organization = models.ForeignKey("accounts.Organization", on_delete=models.CASCADE, related_name="+")
    order = models.ForeignKey("orders.Order", on_delete=models.CASCADE, related_name="attachments")
    kind = models.CharField(max_length=8, choices=KIND_CHOICES, default=PHOTO)
    file = models.FileField(upload_to=_upload_path)
    thumbnail = models.CharField(max_length=255, blank=True)
    mime_type = models.CharField(max_length=100, blank=True)
    size_bytes = models.BigIntegerField(default=0)
    file_name = models.CharField(max_length=255, blank=True)
    created_by = models.ForeignKey("accounts.User", on_delete=models.PROTECT, related_name="+")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        app_label = "orders"
        db_table = "orders_attachment"
        indexes = [models.Index(fields=["order", "kind", "-created_at"], name="order_attach_order_kind_idx")]
