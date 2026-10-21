"""Селекторы: правила видимости, счётчики, справочные выборки."""

from __future__ import annotations

from django.db.models import Count, Prefetch, Q, QuerySet

from apps.accounts.enums import MasterGroup, Role
from apps.accounts.models import User
from apps.core.errors import Forbidden, NotFound, ValidationFailed

from .enums import OrderStatus, RequestStatus
from .models import Order, OrderRequest


def visible_orders(user: User) -> QuerySet[Order]:
    qs = Order.objects.filter(organization_id=user.organization_id)
    if user.is_admin:
        pass
    else:
        qs = qs.filter(
            Q(status=OrderStatus.NEW, work_group=user.work_group) | Q(assignee_id=user.id)
        )
    return qs.select_related("district", "contact", "assignee", "created_by").prefetch_related(
        Prefetch(
            "requests",
            queryset=OrderRequest.objects.filter(status=RequestStatus.PENDING).only(
                "id", "order_id", "kind", "author_id", "status"
            ),
            to_attr="_pending_requests",
        ),
        "contact__phones",
    )


def filter_orders(
    qs: QuerySet[Order],
    *,
    user: User,
    statuses: list[str] | None,
    district_id: int | None,
    assignee: str | None,
) -> QuerySet[Order]:
    if statuses:
        allowed = {s.value for s in OrderStatus}
        bad = [s for s in statuses if s not in allowed]
        if bad:
            raise ValidationFailed(
                {"status": [{"code": "invalid", "message": f"Неизвестные: {bad}"}]}
            )
        qs = qs.filter(status__in=statuses)
    if district_id is not None:
        qs = qs.filter(district_id=district_id)
    if assignee == "me":
        qs = qs.filter(assignee_id=user.id)
    elif assignee:
        try:
            aid = int(assignee)
        except ValueError as exc:
            raise ValidationFailed(
                {"assignee": [{"code": "invalid", "message": "id или me"}]}
            ) from exc
        if user.role == Role.EMPLOYEE and aid != user.id:
            raise Forbidden(code="forbidden_role", title="Сотрудник может смотреть только свои")
        qs = qs.filter(assignee_id=aid)
    return qs.order_by("-created_at", "-id")


def get_visible_order(user: User, order_id: int) -> Order:
    order = visible_orders(user).filter(pk=order_id).first()
    if order is None:
        raise NotFound()
    return order


def order_counts(user: User) -> dict[str, int]:
    counts = visible_orders(user).aggregate(
        new=Count("id", filter=Q(status=OrderStatus.NEW)),
        in_progress=Count("id", filter=Q(status=OrderStatus.IN_PROGRESS)),
        review=Count("id", filter=Q(status=OrderStatus.REVIEW)),
        completed=Count("id", filter=Q(status=OrderStatus.COMPLETED)),
        cancelled=Count("id", filter=Q(status=OrderStatus.CANCELLED)),
    )
    return {k: int(v or 0) for k, v in counts.items()}


def active_order_ids(user: User) -> list[int]:
    """Заказы `in_progress` пользователя. Основной (is_extra=False) — первым."""
    rows = list(
        Order.objects.filter(
            organization_id=user.organization_id,
            assignee_id=user.id,
            status=OrderStatus.IN_PROGRESS,
        )
        .order_by("is_extra", "id")
        .values_list("id", flat=True)
    )
    return rows


def employees_for_assign(
    admin: User, *, query: str = "", work_group: str | None = None
) -> list[dict]:
    """Активные сотрудники организации, свободные — первыми."""
    users = User.objects.filter(
        organization_id=admin.organization_id,
        role=Role.EMPLOYEE,
        is_active=True,
    )
    if work_group:
        if work_group not in {value for value, _ in MasterGroup.choices}:
            raise ValidationFailed(
                {"work_group": [{"code": "invalid", "message": "Неизвестная группа"}]}
            )
        users = users.filter(work_group=work_group)
    if query:
        users = users.filter(Q(full_name__icontains=query) | Q(phone__icontains=query))
    result = []
    for u in users:
        ids = active_order_ids(u)
        result.append(
            {
                "id": u.id,
                "full_name": u.full_name,
                "phone": u.phone,
                "work_group": u.work_group,
                "work_group_label": u.get_work_group_display(),
                "active_order_ids": ids,
            }
        )
    result.sort(key=lambda x: (0 if not x["active_order_ids"] else 1, x["full_name"]))
    return result
