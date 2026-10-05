from __future__ import annotations

from django.db.models import Q, QuerySet

from apps.accounts.models import User
from apps.core.errors import ValidationFailed

from .enums import RequestKind, RequestStatus
from .models import Order, OrderRequest


def visible_requests(user: User) -> QuerySet[OrderRequest]:
    qs = OrderRequest.objects.filter(organization_id=user.organization_id).select_related(
        "order", "author", "resolved_by"
    )
    if user.is_admin:
        return qs
    return qs.filter(author_id=user.id)


def filter_requests(qs: QuerySet[OrderRequest], *, statuses: list[str] | None,
                    kinds: list[str] | None, order_id: int | None) -> QuerySet[OrderRequest]:
    if statuses:
        bad = [s for s in statuses if s not in {v.value for v in RequestStatus}]
        if bad:
            raise ValidationFailed({"status": [{"code": "invalid", "message": f"Неизвестные: {bad}"}]})
        qs = qs.filter(status__in=statuses)
    if kinds:
        bad = [k for k in kinds if k not in {v.value for v in RequestKind}]
        if bad:
            raise ValidationFailed({"kind": [{"code": "invalid", "message": f"Неизвестные: {bad}"}]})
        qs = qs.filter(kind__in=kinds)
    if order_id is not None:
        qs = qs.filter(order_id=order_id)
    return qs.order_by("-created_at", "-id")


def pending_count(user: User) -> int:
    count = visible_requests(user).filter(status=RequestStatus.PENDING).count()
    if user.is_admin:
        count += Order.objects.filter(organization_id=user.organization_id, status="review").count()
    return count
