"""
Права и переходы (03-orders §3.1–3.3). Только чистые проверки над атрибутами объектов —
никаких запросов в БД. Занятость сотрудника при `take`/`assign` проверяет сервис.
"""
from __future__ import annotations

from typing import Literal

from apps.accounts.enums import Role
from apps.accounts.models import User
from apps.core.errors import Conflict, Forbidden, NotFound

from .enums import OrderAccess, OrderAction, OrderStatus, RequestKind
from .models import Order, OrderRequest

# Разрешённые from-статусы для каждого действия.
TRANSITIONS: dict[str, frozenset[str]] = {
    OrderAction.EDIT: frozenset({OrderStatus.NEW, OrderStatus.IN_PROGRESS, OrderStatus.REVIEW}),
    OrderAction.TAKE: frozenset({OrderStatus.NEW}),
    OrderAction.ASSIGN: frozenset({OrderStatus.NEW, OrderStatus.IN_PROGRESS}),
    OrderAction.UNASSIGN: frozenset({OrderStatus.IN_PROGRESS}),
    OrderAction.SUBMIT: frozenset({OrderStatus.IN_PROGRESS}),
    OrderAction.APPROVE: frozenset({OrderStatus.IN_PROGRESS, OrderStatus.REVIEW}),
    OrderAction.RETURN: frozenset({OrderStatus.REVIEW, OrderStatus.COMPLETED}),
    OrderAction.CANCEL: frozenset({OrderStatus.NEW, OrderStatus.IN_PROGRESS, OrderStatus.REVIEW}),
}

REQUEST_ALLOWED_STATUSES: dict[str, frozenset[str]] = {
    RequestKind.EXTRA_ORDER: frozenset({OrderStatus.NEW}),
    RequestKind.CANCEL: frozenset({OrderStatus.IN_PROGRESS, OrderStatus.REVIEW}),
    RequestKind.CHANGE: frozenset({OrderStatus.IN_PROGRESS}),
    RequestKind.RELEASE: frozenset({OrderStatus.IN_PROGRESS}),
}

ADMIN_ONLY = {
    OrderAction.EDIT, OrderAction.ASSIGN, OrderAction.UNASSIGN,
    OrderAction.APPROVE, OrderAction.RETURN, OrderAction.CANCEL,
}
EMPLOYEE_ONLY = {OrderAction.TAKE, OrderAction.SUBMIT}


def access_level(user: User, order: Order) -> Literal["limited", "full"] | None:
    if user.is_admin:
        return OrderAccess.FULL
    if order.status == OrderStatus.NEW:
        return OrderAccess.LIMITED if order.work_group == user.work_group else None
    if order.assignee_id == user.id:
        return OrderAccess.FULL
    return None


def can(user: User, action: str, order: Order) -> bool:
    try:
        assert_can(user, action, order)
    except Exception:  # noqa: BLE001
        return False
    return True


def assert_can(user: User, action: str, order: Order) -> None:
    if access_level(user, order) is None:
        raise NotFound()
    if action in ADMIN_ONLY and not user.is_admin:
        raise Forbidden(code="forbidden_role", title="Только администратор")
    if action in EMPLOYEE_ONLY and user.role != Role.EMPLOYEE:
        raise Forbidden(code="forbidden_role", title="Только сотрудник")
    if action == OrderAction.SUBMIT and order.assignee_id != user.id:
        raise Forbidden(code="not_assignee", title="Только исполнитель")
    if action not in TRANSITIONS:
        raise Conflict(code="invalid_transition", title="Действие невозможно")
    if order.status not in TRANSITIONS[action]:
        raise Conflict(code="invalid_transition", title="Действие невозможно в этом статусе")


def can_request(user: User, kind: str, order: Order) -> bool:
    try:
        assert_can_request(user, kind, order)
    except Exception:  # noqa: BLE001
        return False
    return True


def assert_can_request(user: User, kind: str, order: Order) -> None:
    if access_level(user, order) is None:
        raise NotFound()
    if user.role != Role.EMPLOYEE:
        raise Forbidden(code="forbidden_role", title="Запросы отправляют сотрудники")
    if kind not in REQUEST_ALLOWED_STATUSES:
        raise Conflict(code="invalid_transition", title="Неизвестный вид запроса")
    if order.status not in REQUEST_ALLOWED_STATUSES[kind]:
        raise Conflict(code="invalid_transition", title="Нельзя отправить в этом статусе")
    if kind != RequestKind.EXTRA_ORDER and order.assignee_id != user.id:
        raise Forbidden(code="not_assignee", title="Только исполнитель")


def allowed_actions(
    user: User,
    order: Order,
    *,
    pending_kinds_mine: set[str],
    actor_has_active: bool,
) -> list[str]:
    actions: list[str] = []
    if user.is_admin:
        if order.status in TRANSITIONS[OrderAction.EDIT]:
            actions.append(OrderAction.EDIT)
        if order.status in TRANSITIONS[OrderAction.ASSIGN]:
            actions.append(OrderAction.ASSIGN)
        if order.status in TRANSITIONS[OrderAction.UNASSIGN]:
            actions.append(OrderAction.UNASSIGN)
        if order.status in TRANSITIONS[OrderAction.APPROVE]:
            actions.append(OrderAction.APPROVE)
        if order.status == OrderStatus.REVIEW:
            actions.append(OrderAction.RETURN)
        if order.status == OrderStatus.COMPLETED:
            actions.append(OrderAction.RETURN)
        if order.status in TRANSITIONS[OrderAction.CANCEL]:
            actions.append(OrderAction.CANCEL)
        return actions

    # employee
    if order.status == OrderStatus.NEW:
        if not actor_has_active:
            actions.append(OrderAction.TAKE)
        elif RequestKind.EXTRA_ORDER not in pending_kinds_mine:
            actions.append("request_extra_order")
    if order.assignee_id == user.id and order.status == OrderStatus.IN_PROGRESS:
        actions.append(OrderAction.SUBMIT)
        for kind, key in ((RequestKind.CHANGE, "request_change"),
                          (RequestKind.CANCEL, "request_cancel"),
                          (RequestKind.RELEASE, "request_release")):
            if kind not in pending_kinds_mine:
                actions.append(key)
    if order.assignee_id == user.id and order.status == OrderStatus.REVIEW:
        if RequestKind.CANCEL not in pending_kinds_mine:
            actions.append("request_cancel")
    return actions


def request_allowed_actions(user: User, req: OrderRequest) -> list[str]:
    if req.status != "pending":
        return []
    result: list[str] = []
    if user.is_admin:
        result += ["approve", "reject"]
    if req.author_id == user.id:
        result.append("withdraw")
    return result
