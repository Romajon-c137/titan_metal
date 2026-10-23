"""Доступ к чатам своей организации."""

from __future__ import annotations

from django.db.models import QuerySet

from apps.accounts.models import User
from .models import Conversation


def visible_conversations(user: User) -> QuerySet[Conversation]:
    # WhatsApp is a shared company inbox: every active employee must see new
    # incoming chats immediately, even before a contact gets an order or an
    # assignee. Organization isolation remains mandatory.
    return Conversation.objects.filter(organization_id=user.organization_id)



def can_send(user: User, conversation: Conversation) -> bool:
    return visible_conversations(user).filter(pk=conversation.pk).exists()
