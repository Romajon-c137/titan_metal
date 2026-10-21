"""Сервисы запросов: create/approve/reject/withdraw."""

from __future__ import annotations

from django.db import IntegrityError, transaction
from django.utils import timezone

from apps.accounts.models import User
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.realtime.services import emit

from . import policy, services
from .enums import OrderStatus, RequestKind, RequestStatus
from .models import Order, OrderRequest
from .selectors import active_order_ids


def _lock_request(user: User, req_id: int) -> OrderRequest:
    req = (
        OrderRequest.objects.select_for_update()
        .filter(pk=req_id, organization_id=user.organization_id)
        .first()
    )
    if req is None:
        raise NotFound()
    if not user.is_admin and req.author_id != user.id:
        raise NotFound()
    return req


@transaction.atomic
def create_request(
    *, actor: User, order_id: int, kind: str, comment: str, changes: dict | None = None
) -> OrderRequest:
    order = services._lock_order(actor, order_id)
    policy.assert_can_request(actor, kind, order)

    if kind == RequestKind.EXTRA_ORDER:
        services._lock_users([actor.id])
        if not active_order_ids(actor):
            raise Conflict(
                code="invalid_transition",
                title="Возьмите заказ обычным способом",
                detail="Дополнительный заказ доступен, когда у вас уже есть активный.",
            )

    changes_dict: dict | None = None
    if kind == RequestKind.CHANGE:
        if not changes:
            raise ValidationFailed(
                {"changes": [{"code": "required", "message": "Укажите изменения"}]}
            )
        changes_dict = {}
        for field, new in changes.items():
            current = getattr(order, field, None) if field != "district_id" else order.district_id
            if new != current:
                changes_dict[field] = {"from": current, "to": new}
        if not changes_dict:
            raise ValidationFailed(
                {"changes": [{"code": "no_changes", "message": "Ничего не меняется"}]}
            )
    elif changes:
        raise ValidationFailed(
            {"changes": [{"code": "not_allowed", "message": "Только для kind=change"}]}
        )

    try:
        req = OrderRequest.objects.create(
            organization_id=order.organization_id,
            order=order,
            kind=kind,
            author=actor,
            comment=comment.strip(),
            changes=changes_dict,
        )
    except IntegrityError as exc:
        raise Conflict(code="request_already_pending", title="Такой запрос уже отправлен") from exc

    emit(
        organization_id=order.organization_id,
        type="order_request.created",
        data={"request_id": req.id, "order_id": order.id, "kind": kind, "status": req.status},
        to_admins=True,
        to_user_ids=[actor.id],
    )
    return req


@transaction.atomic
def approve_request(
    *,
    actor: User,
    request_id: int,
    comment: str = "",
    cancel_action: str | None = None,
) -> OrderRequest:
    if not actor.is_admin:
        raise Forbidden(code="forbidden_role", title="Только admin")
    req = _lock_request(actor, request_id)
    if req.status != RequestStatus.PENDING:
        raise Conflict(code="request_not_pending", title="Решение уже принято")

    order = services._lock_order(actor, req.order_id)
    try:
        if req.kind == RequestKind.CANCEL:
            reason = f"Отмена по запросу №{req.id}: {req.comment}"
            if cancel_action == "delete":
                services._apply_cancel(order, actor, reason=reason, request=req)
            elif cancel_action == "move_to_new":
                services._apply_move_to_new(order, actor, reason=reason, request=req)
            else:
                raise ValidationFailed(
                    {
                        "cancel_action": [
                            {
                                "code": "required",
                                "message": "Выберите: удалить заказ или вернуть в новые",
                            }
                        ]
                    }
                )
        elif req.kind == RequestKind.RELEASE:
            services._apply_unassign(
                order, actor, reason=f"Снятие по запросу №{req.id}: {req.comment}", request=req
            )
        elif req.kind == RequestKind.CHANGE:
            if order.status != OrderStatus.IN_PROGRESS:
                raise _not_applicable()
            fields = {k: v["to"] for k, v in (req.changes or {}).items()}
            services._apply_edit(order, actor, fields, request=req)
        elif req.kind == RequestKind.EXTRA_ORDER:
            if order.status != OrderStatus.NEW:
                raise _not_applicable()
            author = User.objects.get(pk=req.author_id)
            services._lock_users([author.id])
            has_active = bool(active_order_ids(author))
            services._apply_assign(order, actor, author, request=req, as_extra=has_active)
    except Conflict as exc:
        if exc.code in {"invalid_transition", "assignee_busy", "employee_has_active_order"}:
            raise _not_applicable(exc.detail or exc.title) from exc
        raise

    req.status = RequestStatus.APPROVED
    req.resolved_by = actor
    req.resolved_at = timezone.now()
    decision = {
        "delete": "Заказ удалён",
        "move_to_new": "Заказ возвращён в «Новые»",
    }.get(cancel_action, "")
    req.resolution_comment = comment.strip() or decision
    req.save(
        update_fields=["status", "resolved_by", "resolved_at", "resolution_comment", "updated_at"]
    )
    emit(
        organization_id=order.organization_id,
        type="order_request.resolved",
        data={"request_id": req.id, "order_id": order.id, "kind": req.kind, "status": req.status},
        to_admins=True,
        to_user_ids=[req.author_id],
    )
    return req


@transaction.atomic
def reject_request(*, actor: User, request_id: int, reason: str) -> OrderRequest:
    if not actor.is_admin:
        raise Forbidden(code="forbidden_role", title="Только admin")
    if len(reason.strip()) < 3:
        raise ValidationFailed(
            {"reason": [{"code": "too_short", "message": "Не короче 3 символов"}]}
        )
    req = _lock_request(actor, request_id)
    if req.status != RequestStatus.PENDING:
        raise Conflict(code="request_not_pending", title="Решение уже принято")
    req.status = RequestStatus.REJECTED
    req.resolved_by = actor
    req.resolved_at = timezone.now()
    req.resolution_comment = reason.strip()
    req.save(
        update_fields=["status", "resolved_by", "resolved_at", "resolution_comment", "updated_at"]
    )
    emit(
        organization_id=req.organization_id,
        type="order_request.resolved",
        data={
            "request_id": req.id,
            "order_id": req.order_id,
            "kind": req.kind,
            "status": req.status,
        },
        to_admins=True,
        to_user_ids=[req.author_id],
    )
    return req


@transaction.atomic
def withdraw_request(*, actor: User, request_id: int) -> OrderRequest:
    req = _lock_request(actor, request_id)
    if req.author_id != actor.id:
        raise NotFound()
    if req.status != RequestStatus.PENDING:
        raise Conflict(code="request_not_pending", title="Решение уже принято")
    req.status = RequestStatus.WITHDRAWN
    req.resolved_at = timezone.now()
    req.resolution_comment = "Отозвано автором"
    req.save(update_fields=["status", "resolved_at", "resolution_comment", "updated_at"])
    emit(
        organization_id=req.organization_id,
        type="order_request.resolved",
        data={
            "request_id": req.id,
            "order_id": req.order_id,
            "kind": req.kind,
            "status": req.status,
        },
        to_admins=True,
        to_user_ids=[actor.id],
    )
    return req


def _not_applicable(detail: str = "Статус заказа не подходит") -> Conflict:
    return Conflict(
        code="request_not_applicable", title="Запрос сейчас нельзя одобрить", detail=detail
    )
