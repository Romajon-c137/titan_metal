"""Сериализация заказов. Единая схема Order c полем access + фильтрация полей на выходе."""

from __future__ import annotations

from decimal import Decimal
from typing import Any

from rest_framework import serializers

from apps.accounts.enums import MasterGroup
from apps.accounts.models import User
from apps.contacts.privacy import client_name

from . import policy, selectors
from .enums import OrderAccess, OrderStatus, RequestKind
from .models import Order, OrderRequest, OrderTransition

# ---- brief helpers ------------------------------------------------


class UserBriefSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    full_name = serializers.CharField()
    photo = serializers.CharField(allow_blank=True)


class ContactBriefSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    display_name = serializers.CharField()
    primary_phone = serializers.CharField(allow_null=True)


def _contact_brief(contact, user) -> dict[str, Any] | None:
    if contact is None:
        return None
    phone = next((p.e164 for p in contact.phones.all() if p.is_primary), None)
    if phone is None and contact.phones.all():
        phone = contact.phones.all()[0].e164
    return {
        "id": contact.id,
        "display_name": contact.display_name
        if user.is_admin
        else client_name(contact.display_name),
        "primary_phone": phone if user.is_admin else None,
    }


# ---- Order -------------------------------------------------------


def serialize_order(user: User, order: Order) -> dict[str, Any]:
    """Единственная точка сериализации заказа. Фильтрует поля по правам."""
    level = policy.access_level(user, order)
    if level is None:
        from apps.core.errors import NotFound

        raise NotFound()

    pending_all = getattr(order, "_pending_requests", [])
    pending_mine = {p.kind for p in pending_all if p.author_id == user.id}
    pending_kinds_visible = (
        [p.kind for p in pending_all]
        if user.is_admin
        else [p.kind for p in pending_all if p.author_id == user.id]
    )
    actor_has_active = bool(selectors.active_order_ids(user)) if not user.is_admin else False
    allowed = policy.allowed_actions(
        user, order, pending_kinds_mine=pending_mine, actor_has_active=actor_has_active
    )

    base = {
        "id": order.id,
        "number": order.number,
        "status": order.status,
        "access": level,
        "title": order.title,
        "work_group": order.work_group,
        "work_group_label": order.get_work_group_display(),
        "district": {"id": order.district_id, "name": order.district.name},
        "version": order.version,
        "created_at": order.created_at.isoformat(),
        "allowed_actions": allowed,
    }
    if level == OrderAccess.LIMITED:
        # employee на новом заказе — всё чувствительное = null
        return {
            **base,
            "description": None,
            "length_meters": None,
            "address": None,
            "contact": None,
            "conversation_id": None,
            "assignee": None,
            "created_by": None,
            "updated_at": None,
            "taken_at": None,
            "submitted_at": None,
            "completed_at": None,
            "cancelled_at": None,
            "last_return_reason": None,
            "is_extra": None,
            "pending_request_kinds": pending_kinds_visible,
            "final_amount": None,
            "total_amount": None,
            "advance_amount": None,
            "employee_amount": None,
        }
    # full
    conversation_id = order.conversation_id
    if conversation_id is None and order.contact_id:
        from apps.conversations.models import Conversation

        conversation_id = (
            Conversation.objects.filter(
                organization_id=order.organization_id, contact_id=order.contact_id
            )
            .order_by("-last_message_at", "-id")
            .values_list("id", flat=True)
            .first()
        )
    hide_money = not user.is_admin  # ADR-0018
    return {
        **base,
        "description": order.description,
        "length_meters": str(order.length_meters) if order.length_meters is not None else None,
        "address": order.address,
        "contact": _contact_brief(order.contact, user),
        "conversation_id": (
            conversation_id
            if user.is_admin
            or (order.assignee_id == user.id and order.status == OrderStatus.IN_PROGRESS)
            else None
        ),
        "assignee": {"id": order.assignee_id, "full_name": order.assignee.full_name, "photo": order.assignee.photo}
        if order.assignee_id
        else None,
        "created_by": {"id": order.created_by_id, "full_name": order.created_by.full_name, "photo": order.created_by.photo},
        "updated_at": order.updated_at.isoformat() if order.updated_at else None,
        "taken_at": order.taken_at.isoformat() if order.taken_at else None,
        "submitted_at": order.submitted_at.isoformat() if order.submitted_at else None,
        "completed_at": order.completed_at.isoformat() if order.completed_at else None,
        "cancelled_at": order.cancelled_at.isoformat() if order.cancelled_at else None,
        "last_return_reason": order.last_return_reason or None,
        "is_extra": order.is_extra,
        "pending_request_kinds": pending_kinds_visible,
        "final_amount": order.final_amount,
        "total_amount": None if hide_money else order.total_amount,
        "advance_amount": None if hide_money else order.advance_amount,
        "employee_amount": order.employee_amount,
    }


# ---- Input сериализаторы ------------------------------------------


class OrderCreateSerializer(serializers.Serializer):
    title = serializers.CharField(min_length=3, max_length=120)
    work_group = serializers.ChoiceField(choices=MasterGroup.choices)
    description = serializers.CharField(
        max_length=2000, allow_blank=True, required=False, default=""
    )
    length_meters = serializers.DecimalField(max_digits=10, decimal_places=2, min_value=Decimal("0.01"),
                                             required=False, allow_null=True)
    district_id = serializers.IntegerField()
    address = serializers.CharField(
        min_length=3, max_length=300, allow_blank=True, required=False, default=""
    )
    contact_id = serializers.IntegerField()
    conversation_id = serializers.IntegerField(required=False, allow_null=True)
    total_amount = serializers.IntegerField(required=False, default=0, min_value=0)
    advance_amount = serializers.IntegerField(required=False, default=0, min_value=0)
    employee_amount = serializers.IntegerField(required=False, default=0, min_value=0)


class OrderEditSerializer(serializers.Serializer):
    version = serializers.IntegerField()
    title = serializers.CharField(min_length=3, max_length=120, required=False)
    work_group = serializers.ChoiceField(choices=MasterGroup.choices, required=False)
    description = serializers.CharField(max_length=2000, required=False, allow_blank=True)
    length_meters = serializers.DecimalField(max_digits=10, decimal_places=2, min_value=Decimal("0.01"),
                                             required=False, allow_null=True)
    district_id = serializers.IntegerField(required=False)
    address = serializers.CharField(min_length=3, max_length=300, allow_blank=True, required=False)
    contact_id = serializers.IntegerField(required=False)
    conversation_id = serializers.IntegerField(required=False, allow_null=True)
    total_amount = serializers.IntegerField(required=False, min_value=0)
    advance_amount = serializers.IntegerField(required=False, min_value=0)
    employee_amount = serializers.IntegerField(required=False, min_value=0)


class AssignBodySerializer(serializers.Serializer):
    assignee_id = serializers.IntegerField()


class CommentBodySerializer(serializers.Serializer):
    comment = serializers.CharField(max_length=500, required=False, allow_blank=True, default="")


class SubmitBodySerializer(serializers.Serializer):
    report_ids = serializers.ListField(
        child=serializers.IntegerField(min_value=1), required=False, allow_empty=True
    )


class ApproveBodySerializer(CommentBodySerializer):
    final_amount = serializers.IntegerField(min_value=0, max_value=2147483647)


class ReasonBodySerializer(serializers.Serializer):
    reason = serializers.CharField(min_length=3, max_length=500)


class UnassignBodySerializer(serializers.Serializer):
    reason = serializers.CharField(max_length=500, required=False, allow_blank=True)


class ReturnBodySerializer(serializers.Serializer):
    reason = serializers.CharField(min_length=3, max_length=500)
    to_pool = serializers.BooleanField(default=False)


# ---- Requests -----------------------------------------------------


def serialize_request(user: User, req: OrderRequest) -> dict[str, Any]:
    order_ref = {
        "id": req.order_id,
        "number": req.order.number,
        "title": req.order.title,
        "status": req.order.status,
    }
    return {
        "id": req.id,
        "kind": req.kind,
        "status": req.status,
        "order": order_ref,
        "author": {"id": req.author_id, "full_name": req.author.full_name, "photo": req.author.photo},
        "comment": req.comment,
        "changes": req.changes,
        "resolved_by": (
            {"id": req.resolved_by_id, "full_name": req.resolved_by.full_name, "photo": req.resolved_by.photo}
            if req.resolved_by_id
            else None
        ),
        "resolution_comment": req.resolution_comment or "",
        "resolved_at": req.resolved_at.isoformat() if req.resolved_at else None,
        "created_at": req.created_at.isoformat(),
        "allowed_actions": policy.request_allowed_actions(user, req),
    }


class OrderRequestCreateSerializer(serializers.Serializer):
    kind = serializers.ChoiceField(choices=RequestKind.choices)
    comment = serializers.CharField(min_length=3, max_length=1000)
    changes = serializers.DictField(required=False, allow_null=True)


class OrderRequestApproveSerializer(serializers.Serializer):
    comment = serializers.CharField(max_length=500, allow_blank=True, required=False, default="")
    cancel_action = serializers.ChoiceField(
        choices=("delete", "move_to_new"), required=False, allow_null=True
    )


class OrderTransitionSerializer(serializers.ModelSerializer):
    actor = UserBriefSerializer(read_only=True)

    class Meta:
        model = OrderTransition
        fields = ("id", "action", "from_status", "to_status", "actor", "comment", "created_at")
