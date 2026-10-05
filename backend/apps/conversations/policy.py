"""Доступ сотрудников к чатам (ADR-0015): только диалог активного заказа."""

from __future__ import annotations

from django.db.models import Q, QuerySet

from apps.accounts.models import User
from apps.orders.enums import OrderStatus
from apps.orders.models import Order

from .models import Conversation


def visible_conversations(user: User) -> QuerySet[Conversation]:
    qs = Conversation.objects.filter(organization_id=user.organization_id)
    if user.is_admin:
        return qs
    active = Order.objects.filter(organization_id=user.organization_id,
                                  assignee_id=user.id, status=OrderStatus.IN_PROGRESS)
    return qs.filter(Q(pk__in=active.exclude(conversation_id=None).values("conversation_id"))
                     | Q(contact_id__in=active.filter(conversation_id=None).values("contact_id")))



def can_send(user: User, conversation: Conversation) -> bool:
    return visible_conversations(user).filter(pk=conversation.pk).exists()
