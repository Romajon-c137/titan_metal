"""Run through manage.py shell; never accept a mode from Telegram directly."""
import json
import os

from django.db import transaction
from apps.conversations.models import Conversation, Message
from apps.orders.models import Order, OrderRequest, OrderTransition, OrderAttachment
from apps.whatsapp.models import InboundWebhook, WhatsAppInstance
from apps.realtime.models import Event
from apps.core.models import IdempotencyRecord


def execute(mode, organization_id):
    instances = WhatsAppInstance.objects.filter(organization_id=organization_id)
    if mode == "status":
        return {
            "chats": Conversation.objects.filter(organization_id=organization_id).count(),
            "messages": Message.objects.filter(organization_id=organization_id).count(),
            "orders": Order.objects.filter(organization_id=organization_id).count(),
            "whatsapp_active": instances.filter(is_active=True).exists(),
        }
    if mode == "resume":
        return {"enabled_instances": instances.update(is_active=True)}
    if mode != "clear":
        raise ValueError("Unsupported mode")
    from apps.accounts.models import Organization
    # Physical media cleanup is supported only for a dedicated single-company installation.
    if Organization.objects.count() != 1 or not Organization.objects.filter(pk=organization_id).exists():
        raise RuntimeError("Reset requires a dedicated single-company installation")
    before = execute("status", organization_id)
    with transaction.atomic():
        instances.update(is_active=False)
        # Dependents with PROTECT must be removed in this order. QuerySet deletion
        # deliberately bypasses append-only instance methods during this reset.
        transitions = OrderTransition.objects.filter(organization_id=organization_id)
        transitions.delete()
        OrderRequest.objects.filter(organization_id=organization_id).delete()
        OrderAttachment.objects.filter(organization_id=organization_id).delete()
        Order.objects.filter(organization_id=organization_id).delete()
        Message.objects.filter(organization_id=organization_id).delete()
        Conversation.objects.filter(organization_id=organization_id).delete()
        InboundWebhook.objects.filter(instance__organization_id=organization_id).delete()
        Event.objects.filter(organization_id=organization_id).delete()
        IdempotencyRecord.objects.filter(user__organization_id=organization_id).delete()
    return {"deleted": before, "after": execute("status", organization_id)}


if os.environ.get("CONTROL_MODE"):
    mode = os.environ["CONTROL_MODE"]
    result = execute(mode, int(os.environ["CONTROL_ORG_ID"]))
    print(json.dumps(result, ensure_ascii=False))
    if mode == "clear":
        assert result["after"]["chats"] == result["after"]["messages"] == result["after"]["orders"] == 0
        print("RESET_COMPLETE")
