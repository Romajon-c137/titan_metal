"""
Сервисы заказов: create/edit/take/assign/unassign/submit/approve/return/cancel.
Двухуровневая структура (03-orders §3.5): публичный сервис — блокировка + вызов _apply_*.
"""

from __future__ import annotations

from typing import Any

from django.db import IntegrityError, transaction
from django.utils import timezone

from apps.accounts.enums import MasterGroup, Role
from apps.accounts.models import User
from apps.contacts.models import Contact
from apps.core.counters import OrganizationCounter, next_value
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.districts.models import District
from apps.realtime.services import emit

from . import policy
from .enums import EXPIRING_ACTIONS, OrderAction, OrderStatus, RequestStatus
from .events import audience_for
from .models import Order, OrderRequest, OrderTransition
from .selectors import active_order_ids

# ----------------------- helpers ---------------------------------


def _lock_order(user: User, order_id: int) -> Order:
    """Блокирует заказ (select_for_update) и проверяет видимость."""
    order = (
        Order.objects.select_for_update()
        .filter(pk=order_id, organization_id=user.organization_id)
        .first()
    )
    if order is None:
        raise NotFound()
    if policy.access_level(user, order) is None:
        raise NotFound()
    return order


def _lock_users(ids: list[int]) -> None:
    """Строгий порядок — по возрастанию id (01-system §1.5)."""
    unique = sorted({i for i in ids if i is not None})
    if unique:
        list(User.objects.select_for_update().filter(pk__in=unique).order_by("pk"))


def _assert_contact_route_available(order: Order, assignee: User) -> None:
    """Keep a client's active PBX route unambiguous.

    Employees without an extension do not participate in PBX routing. Locking
    the contact serializes concurrent take/assign operations for the same
    client, so two different extensions cannot become active at once.
    """
    extension = assignee.pbx_extension.strip()
    if not extension:
        return
    Contact.objects.select_for_update().get(pk=order.contact_id)
    conflicting = (
        Order.objects.filter(
            organization_id=order.organization_id,
            contact_id=order.contact_id,
            status=OrderStatus.IN_PROGRESS,
            assignee__is_active=True,
        )
        .exclude(pk=order.pk)
        .exclude(assignee__pbx_extension="")
        .exclude(assignee__pbx_extension=extension)
        .values_list("id", flat=True)
    )
    conflict_ids = list(conflicting)
    if conflict_ids:
        raise Conflict(
            code="contact_has_active_pbx_route",
            title="Клиент уже привязан к другому внутреннему номеру",
            meta={"active_order_ids": conflict_ids},
        )


def _append_transition(
    *,
    order: Order,
    action: str,
    from_status: str | None,
    to_status: str,
    actor: User,
    comment: str = "",
    changes: dict | None = None,
    request: OrderRequest | None = None,
) -> None:
    OrderTransition.objects.create(
        organization_id=order.organization_id,
        order=order,
        action=action,
        from_status=from_status,
        to_status=to_status,
        actor=actor,
        comment=comment,
        changes=changes,
        request=request,
    )


def _expire_pending(order: Order, actor: User, *, exclude_request_id: int | None = None) -> None:
    qs = OrderRequest.objects.filter(order=order, status=RequestStatus.PENDING)
    if exclude_request_id is not None:
        qs = qs.exclude(pk=exclude_request_id)
    now = timezone.now()
    for req in qs.select_for_update():
        req.status = RequestStatus.EXPIRED
        req.resolved_at = now
        req.resolution_comment = "Автоматически: изменился заказ"
        req.save(update_fields=["status", "resolved_at", "resolution_comment"])
        emit(
            organization_id=order.organization_id,
            type="order_request.resolved",
            data={
                "request_id": req.id,
                "order_id": order.id,
                "kind": req.kind,
                "status": req.status,
            },
            to_admins=True,
            to_user_ids=[req.author_id],
        )


# ----------------------- public: create ---------------------------


@transaction.atomic
def create_order(
    *,
    actor: User,
    title: str,
    work_group: str = MasterGroup.PRIMARY,
    description: str = "",
    district_id: int,
    address: str,
    contact_id: int,
    conversation_id: int | None = None,
    total_amount: int = 0,
    advance_amount: int = 0,
    employee_amount: int = 0,
) -> Order:
    if not actor.is_admin:
        raise Forbidden(code="forbidden_role", title="Только admin")
    district = District.objects.filter(
        pk=district_id, organization_id=actor.organization_id, is_active=True
    ).first()
    if district is None:
        raise ValidationFailed({"district_id": [{"code": "invalid", "message": "Район не найден"}]})
    contact = Contact.objects.filter(pk=contact_id, organization_id=actor.organization_id).first()
    if contact is None:
        raise ValidationFailed(
            {"contact_id": [{"code": "invalid", "message": "Контакт не найден"}]}
        )
    if conversation_id is not None:
        from apps.conversations.models import Conversation

        if not Conversation.objects.filter(
            pk=conversation_id, organization_id=actor.organization_id, contact_id=contact.id
        ).exists():
            raise ValidationFailed(
                {
                    "conversation_id": [
                        {"code": "invalid", "message": "Чат не принадлежит выбранному клиенту"}
                    ]
                }
            )

    number = next_value(actor.organization_id, OrganizationCounter.ORDER_NUMBER)
    order = Order.objects.create(
        organization_id=actor.organization_id,
        number=number,
        title=title.strip(),
        work_group=work_group,
        description=description.strip(),
        district=district,
        address=address.strip(),
        contact=contact,
        conversation_id=conversation_id,
        status=OrderStatus.NEW,
        created_by=actor,
        total_amount=total_amount,
        advance_amount=advance_amount,
        employee_amount=employee_amount,
    )
    _append_transition(
        order=order,
        action=OrderAction.CREATE,
        from_status=None,
        to_status=OrderStatus.NEW,
        actor=actor,
    )
    emit(
        organization_id=order.organization_id,
        type="order.created",
        data={"order_id": order.id, "status": order.status, "version": order.version},
        to_all=True,
    )
    return order


# ----------------------- internal transitions --------------------


def _apply_take(order: Order, actor: User, *, request: OrderRequest | None = None) -> Order:
    policy.assert_can(actor, OrderAction.TAKE, order)
    _lock_users([actor.id])
    current = User.objects.get(pk=actor.id)
    if (
        not current.is_active
        or current.role != Role.EMPLOYEE
        or current.token_version != actor.token_version
    ):
        raise Forbidden(title="Доступ сотрудника изменён. Войдите заново")
    if current.work_group != order.work_group:
        raise Forbidden(
            code="wrong_work_group", title="Заказ предназначен для другой группы мастеров"
        )
    if active_order_ids(actor):
        raise Conflict(
            code="employee_has_active_order",
            title="У вас уже есть заказ в работе",  # noqa: RUF001
            meta={"active_order_ids": active_order_ids(actor)},
        )
    _assert_contact_route_available(order, current)
    before = order.status
    order.status = OrderStatus.IN_PROGRESS
    order.assignee = actor
    order.taken_at = timezone.now()
    order.is_extra = False
    order.version += 1
    try:
        with transaction.atomic():
            order.save(
                update_fields=[
                    "status",
                    "assignee",
                    "taken_at",
                    "is_extra",
                    "version",
                    "updated_at",
                ]
            )
    except IntegrityError as exc:
        raise Conflict(
            code="employee_has_active_order",
            title="У вас уже есть заказ в работе",  # noqa: RUF001
        ) from exc
    _after_transition(order, actor, OrderAction.TAKE, before, comment="", request=request)
    return order


def _apply_assign(
    order: Order,
    actor: User,
    assignee: User,
    *,
    request: OrderRequest | None = None,
    as_extra: bool = False,
) -> Order:
    policy.assert_can(actor, OrderAction.ASSIGN, order)
    if (
        assignee.role != Role.EMPLOYEE
        or not assignee.is_active
        or assignee.organization_id != actor.organization_id
    ):
        raise ValidationFailed(
            {
                "assignee_id": [
                    {"code": "invalid", "message": "Только активный сотрудник этой организации"}
                ]
            }
        )
    if assignee.work_group != order.work_group:
        raise ValidationFailed(
            {
                "assignee_id": [
                    {
                        "code": "wrong_work_group",
                        "message": "Выберите мастера из группы заказа",
                    }
                ]
            }
        )
    if (
        order.status == OrderStatus.IN_PROGRESS
        and order.assignee_id == assignee.id
        and not as_extra
    ):
        raise ValidationFailed(
            {
                "assignee_id": [
                    {"code": "same_assignee", "message": "Этот сотрудник уже исполнитель"}
                ]
            }
        )
    _lock_users([assignee.id] + ([order.assignee_id] if order.assignee_id else []))
    _assert_contact_route_available(order, assignee)
    if not as_extra and active_order_ids(assignee):
        raise Conflict(
            code="employee_has_active_order",
            title="Сотрудник занят",
            meta={"active_order_ids": active_order_ids(assignee)},
        )
    before = order.status
    prev_assignee_id = order.assignee_id
    order.status = OrderStatus.IN_PROGRESS
    order.assignee = assignee
    order.taken_at = timezone.now()
    order.is_extra = as_extra
    order.version += 1
    try:
        with transaction.atomic():
            order.save(
                update_fields=[
                    "status",
                    "assignee",
                    "taken_at",
                    "is_extra",
                    "version",
                    "updated_at",
                ]
            )
    except IntegrityError as exc:
        raise Conflict(code="employee_has_active_order", title="Сотрудник занят") from exc
    _after_transition(
        order,
        actor,
        OrderAction.ASSIGN,
        before,
        comment="",
        request=request,
        changes={"assignee_id": [prev_assignee_id, assignee.id]},
        prev_assignee_id=prev_assignee_id,
    )
    return order


def _apply_unassign(
    order: Order, actor: User, *, reason: str, request: OrderRequest | None = None
) -> Order:
    policy.assert_can(actor, OrderAction.UNASSIGN, order)
    if len(reason.strip()) < 3:
        raise ValidationFailed(
            {"reason": [{"code": "too_short", "message": "Не короче 3 символов"}]}  # noqa: RUF001
        )
    before = order.status
    prev_assignee_id = order.assignee_id
    order.status = OrderStatus.NEW
    order.assignee = None
    order.taken_at = None
    order.is_extra = False
    order.last_return_reason = reason
    order.version += 1
    order.save(
        update_fields=[
            "status",
            "assignee",
            "taken_at",
            "is_extra",
            "last_return_reason",
            "version",
            "updated_at",
        ]
    )
    _after_transition(
        order,
        actor,
        OrderAction.UNASSIGN,
        before,
        comment=reason,
        request=request,
        prev_assignee_id=prev_assignee_id,
    )
    return order


def _apply_move_to_new(order: Order, actor: User, *, reason: str, request: OrderRequest) -> Order:
    """Return an employee cancellation request to the unassigned new pool."""
    if not actor.is_admin:
        raise Forbidden(code="forbidden_role", title="Только администратор")
    if order.status not in {OrderStatus.IN_PROGRESS, OrderStatus.REVIEW}:
        raise Conflict(code="invalid_transition", title="Действие невозможно в этом статусе")
    before = order.status
    prev_assignee_id = order.assignee_id
    order.status = OrderStatus.NEW
    order.assignee = None
    order.taken_at = None
    order.submitted_at = None
    order.final_amount = None
    order.is_extra = False
    order.last_return_reason = reason
    order.cancelled_at = None
    order.version += 1
    order.save(
        update_fields=[
            "status",
            "assignee",
            "taken_at",
            "submitted_at",
            "final_amount",
            "is_extra",
            "last_return_reason",
            "cancelled_at",
            "version",
            "updated_at",
        ]
    )
    _after_transition(
        order,
        actor,
        OrderAction.UNASSIGN,
        before,
        comment=reason,
        request=request,
        prev_assignee_id=prev_assignee_id,
    )
    return order


def _apply_submit(order: Order, actor: User, *, report_ids: list[int] | None = None) -> Order:
    from .models_attachments import OrderAttachment

    policy.assert_can(actor, OrderAction.SUBMIT, order)
    # Требуем хотя бы одно фото-отчёт: либо переданное сейчас в report_ids, либо уже прикреплённое.
    existing = OrderAttachment.objects.filter(order=order, kind=OrderAttachment.REPORT).exists()
    if report_ids:
        attachments = OrderAttachment.objects.filter(order=order, pk__in=report_ids)
        if attachments.count() != len(set(report_ids)):
            raise ValidationFailed(
                {"report_ids": [{"code": "invalid", "message": "Фото не принадлежит этому заказу"}]}
            )
        attachments.update(kind=OrderAttachment.REPORT)
        existing = True
    if not existing:
        raise ValidationFailed(
            {"report": [{"code": "required", "message": "Прикрепите фото-отчёт"}]}
        )
    before = order.status
    # Окончательную сумму вводит администратор только при одобрении.
    # Сбрасываем старое значение для заказов, возвращённых на доработку.
    order.final_amount = None
    order.status = OrderStatus.REVIEW
    order.submitted_at = timezone.now()
    order.version += 1
    order.save(update_fields=["status", "submitted_at", "final_amount", "version", "updated_at"])
    _after_transition(order, actor, OrderAction.SUBMIT, before)
    return order


def _apply_approve(order: Order, actor: User, *, final_amount: int, comment: str = "") -> Order:
    policy.assert_can(actor, OrderAction.APPROVE, order)
    if (
        isinstance(final_amount, bool)
        or not isinstance(final_amount, int)
        or not 0 <= final_amount <= 2147483647
    ):
        raise ValidationFailed(
            {"final_amount": [{"code": "invalid", "message": "Укажите окончательную сумму"}]}
        )
    before = order.status
    order.final_amount = final_amount
    order.status = OrderStatus.COMPLETED
    order.completed_at = timezone.now()
    order.version += 1
    order.save(
        update_fields=[
            "status",
            "completed_at",
            "final_amount",
            "version",
            "updated_at",
        ]
    )
    _after_transition(
        order,
        actor,
        OrderAction.APPROVE,
        before,
        comment=comment,
        changes={"final_amount": final_amount},
    )
    return order


def _apply_return(order: Order, actor: User, *, reason: str, to_pool: bool) -> Order:
    policy.assert_can(actor, OrderAction.RETURN, order)
    if len(reason.strip()) < 3:
        raise ValidationFailed(
            {"reason": [{"code": "too_short", "message": "Не короче 3 символов"}]}  # noqa: RUF001
        )
    before = order.status
    if before == OrderStatus.COMPLETED:
        previous_final_amount = order.final_amount
        order.status = OrderStatus.REVIEW
        order.completed_at = None
        order.final_amount = None
        order.last_return_reason = reason.strip()
        order.version += 1
        order.save(update_fields=[
            "status", "completed_at", "final_amount", "last_return_reason", "version", "updated_at"
        ])
        _after_transition(
            order, actor, OrderAction.RETURN, before, comment=reason.strip(),
            changes={"final_amount": [previous_final_amount, None]},
        )
        return order
    if to_pool:
        prev_assignee_id = order.assignee_id
        order.status = OrderStatus.NEW
        order.assignee = None
        order.taken_at = None
        order.submitted_at = None
        order.is_extra = False
        order.last_return_reason = reason
        order.version += 1
        order.save()
        _after_transition(
            order,
            actor,
            OrderAction.RETURN,
            before,
            comment=reason,
            prev_assignee_id=prev_assignee_id,
        )
        return order
    if not order.is_extra:
        others = (
            Order.objects.filter(
                assignee_id=order.assignee_id, status=OrderStatus.IN_PROGRESS, is_extra=False
            )
            .exclude(pk=order.id)
            .exists()
        )
        if others:
            raise Conflict(
                code="assignee_busy",
                title="Исполнитель занят",
                detail="Верните заказ в общий список.",
            )
    _assert_contact_route_available(order, order.assignee)
    order.status = OrderStatus.IN_PROGRESS
    order.submitted_at = None
    order.last_return_reason = reason
    order.version += 1
    order.save(
        update_fields=["status", "submitted_at", "last_return_reason", "version", "updated_at"]
    )
    _after_transition(order, actor, OrderAction.RETURN, before, comment=reason)
    return order


def _apply_cancel(
    order: Order, actor: User, *, reason: str, request: OrderRequest | None = None
) -> Order:
    policy.assert_can(actor, OrderAction.CANCEL, order)
    if len(reason.strip()) < 3:
        raise ValidationFailed(
            {"reason": [{"code": "too_short", "message": "Не короче 3 символов"}]}  # noqa: RUF001
        )
    before = order.status
    order.status = OrderStatus.CANCELLED
    order.cancelled_at = timezone.now()
    order.version += 1
    order.save(update_fields=["status", "cancelled_at", "version", "updated_at"])
    _after_transition(order, actor, OrderAction.CANCEL, before, comment=reason, request=request)
    return order


def _apply_edit(
    order: Order, actor: User, fields: dict[str, Any], *, request: OrderRequest | None = None
) -> Order:
    policy.assert_can(actor, OrderAction.EDIT, order)
    changes: dict[str, list] = {}
    if "work_group" in fields and fields["work_group"] != order.work_group:
        if order.status != OrderStatus.NEW:
            raise Conflict(
                code="invalid_transition",
                title="Группу можно изменить только у нового заказа",  # noqa: RUF001
            )
        changes["work_group"] = [order.work_group, fields["work_group"]]
        order.work_group = fields["work_group"]
    if "title" in fields and fields["title"].strip() != order.title:
        changes["title"] = [order.title, fields["title"].strip()]
        order.title = fields["title"].strip()
    if "description" in fields and fields["description"].strip() != order.description:
        changes["description"] = [order.description, fields["description"].strip()]
        order.description = fields["description"].strip()
    if "address" in fields and fields["address"].strip() != order.address:
        changes["address"] = [order.address, fields["address"].strip()]
        order.address = fields["address"].strip()
    if "district_id" in fields and fields["district_id"] != order.district_id:
        district = District.objects.filter(
            pk=fields["district_id"], organization_id=order.organization_id, is_active=True
        ).first()
        if district is None:
            raise ValidationFailed(
                {"district_id": [{"code": "invalid", "message": "Район не найден"}]}
            )
        changes["district_id"] = [order.district_id, district.id]
        order.district = district
    if "contact_id" in fields and fields["contact_id"] != order.contact_id:
        contact = Contact.objects.filter(
            pk=fields["contact_id"], organization_id=order.organization_id
        ).first()
        if contact is None:
            raise ValidationFailed(
                {"contact_id": [{"code": "invalid", "message": "Контакт не найден"}]}
            )
        changes["contact_id"] = [order.contact_id, contact.id]
        order.contact = contact
        if "conversation_id" not in fields:
            fields = {**fields, "conversation_id": None}
    if "conversation_id" in fields:
        conversation_id = fields["conversation_id"]
        if conversation_id is not None:
            from apps.conversations.models import Conversation

            if not Conversation.objects.filter(
                pk=conversation_id,
                organization_id=order.organization_id,
                contact_id=order.contact_id,
            ).exists():
                raise ValidationFailed(
                    {
                        "conversation_id": [
                            {"code": "invalid", "message": "Чат не принадлежит выбранному клиенту"}
                        ]
                    }
                )
        if conversation_id != order.conversation_id:
            changes["conversation_id"] = [order.conversation_id, conversation_id]
            order.conversation_id = conversation_id
    for money_field in ("total_amount", "advance_amount", "employee_amount"):
        if money_field in fields and fields[money_field] != getattr(order, money_field):
            changes[money_field] = [getattr(order, money_field), fields[money_field]]
            setattr(order, money_field, fields[money_field])

    if not changes:
        return order

    if order.status == OrderStatus.IN_PROGRESS and order.assignee_id:
        _assert_contact_route_available(order, order.assignee)

    before = order.status
    order.version += 1
    order.save()
    _after_transition(order, actor, OrderAction.EDIT, before, changes=changes, request=request)
    return order


def _after_transition(
    order: Order,
    actor: User,
    action: str,
    before: str,
    *,
    comment: str = "",
    changes: dict | None = None,
    request: OrderRequest | None = None,
    prev_assignee_id: int | None = None,
) -> None:
    _append_transition(
        order=order,
        action=action,
        from_status=before,
        to_status=order.status,
        actor=actor,
        comment=comment,
        changes=changes,
        request=request,
    )
    if action in EXPIRING_ACTIONS:
        _expire_pending(order, actor, exclude_request_id=request.id if request else None)
    event_name = {
        OrderAction.TAKE: "taken",
        OrderAction.ASSIGN: "assigned",
        OrderAction.UNASSIGN: "unassigned",
        OrderAction.SUBMIT: "submitted",
        OrderAction.APPROVE: "approved",
        OrderAction.RETURN: "returned",
        OrderAction.CANCEL: "cancelled",
        OrderAction.EDIT: "updated",
    }[action]
    event_type = f"order.{event_name}"
    emit(
        organization_id=order.organization_id,
        type=event_type,
        data={"order_id": order.id, "status": order.status, "version": order.version},
        **audience_for(
            order, before, prev_assignee_id if prev_assignee_id is not None else order.assignee_id
        ),
    )
    if action in {OrderAction.TAKE, OrderAction.ASSIGN} and order.assignee_id:
        from .whatsapp_notifications import queue_assignment_introduction

        queue_assignment_introduction(order=order, assignee=order.assignee)


# ----------------------- public transitions ----------------------


def take_order(*, actor: User, order_id: int) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_take(order, actor)


def assign_order(*, actor: User, order_id: int, assignee_id: int) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        assignee = User.objects.filter(pk=assignee_id).first()
        if assignee is None:
            raise ValidationFailed(
                {"assignee_id": [{"code": "invalid", "message": "Пользователь не найден"}]}
            )
        return _apply_assign(order, actor, assignee)


def unassign_order(*, actor: User, order_id: int, reason: str) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_unassign(order, actor, reason=reason)


def submit_order(*, actor: User, order_id: int, report_ids: list[int] | None = None) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_submit(order, actor, report_ids=report_ids)


def approve_order(*, actor: User, order_id: int, final_amount: int, comment: str = "") -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_approve(order, actor, final_amount=final_amount, comment=comment)


@transaction.atomic
def ensure_order_conversation(*, actor: User, order_id: int) -> int:
    """Find or create the order contact's private chat without sending anything."""
    order = _lock_order(actor, order_id)
    if policy.access_level(actor, order) != "full":
        raise Forbidden(code="full_access_required", title="Нужен полный доступ к заказу")
    if order.conversation_id is not None:
        return order.conversation_id

    from apps.contacts.models import ContactPhone
    from apps.conversations.models import Conversation
    from apps.core.phones import to_wa_chat_id
    from apps.whatsapp.models import WhatsAppInstance

    phone = (
        ContactPhone.objects.select_for_update()
        .filter(contact_id=order.contact_id, is_primary=True)
        .first()
    )
    if phone is None:
        raise ValidationFailed(
            {"contact": [{"code": "phone_required", "message": "У клиента нет основного номера"}]}
        )
    instance = (
        WhatsAppInstance.objects.filter(
            organization_id=order.organization_id, is_active=True
        )
        .order_by("id")
        .first()
    )
    if instance is None:
        raise ValidationFailed(
            {"conversation": [{"code": "not_configured", "message": "WhatsApp не подключён"}]}
        )

    chat_id = to_wa_chat_id(phone.e164)
    conversation, _ = Conversation.objects.select_for_update().get_or_create(
        instance=instance,
        wa_chat_id=chat_id,
        defaults={
            "organization_id": order.organization_id,
            "kind": "private",
            "contact_id": order.contact_id,
            "title": order.contact.display_name,
        },
    )
    if conversation.kind != "private":
        raise Conflict(code="invalid_conversation", title="Номер связан не с личным диалогом")
    changed_fields = []
    if conversation.contact_id != order.contact_id:
        conversation.contact_id = order.contact_id
        changed_fields.append("contact")
    if conversation.title != order.contact.display_name:
        conversation.title = order.contact.display_name
        changed_fields.append("title")
    if changed_fields:
        conversation.save(update_fields=[*changed_fields, "updated_at"])
    if phone.wa_chat_id != chat_id:
        phone.wa_chat_id = chat_id
        phone.save(update_fields=["wa_chat_id"])

    order.conversation_id = conversation.id
    order.version += 1
    order.save(update_fields=["conversation_id", "version", "updated_at"])
    emit(
        organization_id=order.organization_id,
        type="order.updated",
        data={"order_id": order.id, "status": order.status, "version": order.version},
        to_all=True,
    )
    return conversation.id


def return_order(*, actor: User, order_id: int, reason: str, to_pool: bool) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_return(order, actor, reason=reason, to_pool=to_pool)


def cancel_order(*, actor: User, order_id: int, reason: str) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        return _apply_cancel(order, actor, reason=reason)


def edit_order(*, actor: User, order_id: int, version: int, **fields) -> Order:
    with transaction.atomic():
        order = _lock_order(actor, order_id)
        if order.version != version:
            raise Conflict(
                code="version_conflict",
                title="Заказ уже был изменён",
                meta={"current_version": order.version},
            )
        return _apply_edit(order, actor, fields)
