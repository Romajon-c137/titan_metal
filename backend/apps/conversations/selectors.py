from __future__ import annotations

from django.db.models import F, OuterRef, Q, QuerySet, Subquery
from django.db.models.fields.json import KeyTextTransform
from django.db.models.functions import Coalesce

from apps.accounts.models import User
from apps.orders.models import Order

from .models import Message
from .policy import visible_conversations


def conversation_list(user: User) -> QuerySet:
    latest_order = Order.objects.filter(
        organization_id=OuterRef("organization_id"), contact_id=OuterRef("contact_id")
    )
    if not user.is_admin:
        latest_order = latest_order.filter(
            Q(assignee_id=user.id) | Q(status="new", work_group=user.work_group)
        )
    latest_order = latest_order.order_by("-created_at", "-id").values("status")[:1]
    peer = (
        Message.objects.filter(
            conversation_id=OuterRef("pk"), direction="in", payload__peer_name__isnull=False
        )
        .annotate(name=KeyTextTransform("peer_name", "payload"))
        .order_by(Coalesce("provider_timestamp", "created_at").desc(), "-id")
        .values("name")[:1]
    )
    return (
        visible_conversations(user)
        .filter(is_archived=False)
        .select_related("contact", "instance")
        .annotate(verified_peer_name=Subquery(peer), latest_order_status=Subquery(latest_order))
        .order_by(F("last_message_at").desc(nulls_last=True), "-id")
    )


def conversation_title(conversation) -> str:
    if conversation.kind == "group":
        return conversation.title or "Группа"
    if conversation.contact_id and conversation.contact.created_by_id:
        return conversation.contact.display_name
    return (
        getattr(conversation, "verified_peer_name", None)
        or (conversation.contact.display_name if conversation.contact_id else "")
        or f"+{conversation.wa_chat_id.split('@')[0]}"
    )


def messages_for(user: User, conversation_id: int) -> QuerySet[Message]:
    conv = visible_conversations(user).filter(pk=conversation_id).first()
    if conv is None:
        return Message.objects.none()
    return (
        conv.messages.filter(
            Q(payload__hidden_user_ids__isnull=True)
            | ~Q(payload__hidden_user_ids__contains=[user.id])
        )
        .select_related("quoted", "sender_user")
        .order_by(Coalesce("provider_timestamp", "created_at").desc(), "-id")
    )


def latest_location(user: User, conversation_id: int) -> Message | None:
    from apps.core.errors import NotFound

    if not visible_conversations(user).filter(pk=conversation_id).exists():
        raise NotFound()
    return (
        messages_for(user, conversation_id)
        .filter(type="location", direction=Message.IN, deleted_at__isnull=True)
        .filter(
            Q(payload__latitude__isnull=False, payload__longitude__isnull=False)
            | Q(
                payload__locationMessageData__latitude__isnull=False,
                payload__locationMessageData__longitude__isnull=False,
            )
        )
        .first()
    )
