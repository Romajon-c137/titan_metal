"""Селекторы: правила видимости, счётчики, справочные выборки."""

from __future__ import annotations

from datetime import datetime

from django.db.models import CharField, Count, Prefetch, Q, QuerySet
from django.db.models.functions import Cast
from django.utils.dateparse import parse_date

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
    query: str = "",
) -> QuerySet[Order]:
    if statuses:
        allowed = {s.value for s in OrderStatus}
        bad = [s for s in statuses if s not in allowed]
        if bad:
            raise ValidationFailed(
                {"status": [{"code": "invalid", "message": f"Неизвестные: {bad}"}]}
            )
        qs = qs.filter(status__in=statuses)
    search = query.strip()[:200]
    if search:
        # Search before cursor pagination. Aliases make numeric/date values
        # searchable without loading the current page into application memory.
        qs = qs.alias(
            search_number=Cast("number", CharField()),
            search_total=Cast("total_amount", CharField()),
            search_advance=Cast("advance_amount", CharField()),
            search_employee=Cast("employee_amount", CharField()),
            search_final=Cast("final_amount", CharField()),
            search_created_at=Cast("created_at", CharField()),
            search_updated_at=Cast("updated_at", CharField()),
            search_taken_at=Cast("taken_at", CharField()),
            search_submitted_at=Cast("submitted_at", CharField()),
            search_completed_at=Cast("completed_at", CharField()),
        )
        conditions = (
            Q(search_number__icontains=search)
            | Q(title__icontains=search)
            | Q(description__icontains=search)
            | Q(address__icontains=search)
            | Q(district__name__icontains=search)
            | Q(contact__display_name__icontains=search)
            | Q(assignee__full_name__icontains=search)
            | Q(assignee__phone__icontains=search)
            | Q(assignee__pbx_extension__icontains=search)
            | Q(created_by__full_name__icontains=search)
            | Q(created_by__phone__icontains=search)
            | Q(last_return_reason__icontains=search)
            | Q(search_total__icontains=search)
            | Q(search_advance__icontains=search)
            | Q(search_employee__icontains=search)
            | Q(search_final__icontains=search)
            | Q(search_created_at__icontains=search)
            | Q(search_updated_at__icontains=search)
            | Q(search_taken_at__icontains=search)
            | Q(search_submitted_at__icontains=search)
            | Q(search_completed_at__icontains=search)
        )
        lowered = search.casefold()
        if lowered in "основная":
            conditions |= Q(work_group=MasterGroup.PRIMARY)
        if lowered in "уличная":
            conditions |= Q(work_group=MasterGroup.STREET)
        if lowered in "дополнительный":
            conditions |= Q(is_extra=True)
        digits = "".join(character for character in search if character.isdigit())
        if len(digits) >= 3:
            conditions |= Q(contact__phones__e164__icontains=digits)
        if digits and all(character.isdigit() or character.isspace() for character in search):
            conditions |= (
                Q(search_number__icontains=digits)
                | Q(search_total__icontains=digits)
                | Q(search_advance__icontains=digits)
                | Q(search_employee__icontains=digits)
                | Q(search_final__icontains=digits)
            )
        parsed_date = parse_date(search)
        if parsed_date is None:
            try:
                parsed_date = datetime.strptime(search, "%d.%m.%Y").date()
            except ValueError:
                pass
        if parsed_date:
            conditions |= (
                Q(created_at__date=parsed_date)
                | Q(updated_at__date=parsed_date)
                | Q(taken_at__date=parsed_date)
                | Q(submitted_at__date=parsed_date)
                | Q(completed_at__date=parsed_date)
            )
        qs = qs.filter(conditions).distinct()
    if not search and district_id is not None:
        qs = qs.filter(district_id=district_id)
    if not search and assignee == "me":
        qs = qs.filter(assignee_id=user.id)
    elif not search and assignee:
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
                "photo": u.photo,
                "work_group": u.work_group,
                "work_group_label": u.get_work_group_display(),
                "active_order_ids": ids,
            }
        )
    result.sort(key=lambda x: (0 if not x["active_order_ids"] else 1, x["full_name"]))
    return result
