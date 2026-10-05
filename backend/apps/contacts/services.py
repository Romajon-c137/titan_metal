"""Сервисы contacts."""

from __future__ import annotations

from django.db import transaction

from apps.accounts.models import User
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.core.phones import normalize_phone, to_wa_chat_id

from .models import Contact, ContactPhone


@transaction.atomic
def create_contact(
    *,
    actor: User,
    display_name: str,
    phone: str,
    note: str = "",
    create_whatsapp_chat: bool = False,
) -> Contact:
    e164 = normalize_phone(phone)
    existing = ContactPhone.objects.filter(organization_id=actor.organization_id, e164=e164).first()
    if existing:
        raise Conflict(
            code="contact_phone_exists",
            title="Такой номер уже есть в контактах",
            meta={"contact_id": existing.contact_id},
        )
    contact = Contact.objects.create(
        organization_id=actor.organization_id,
        display_name=display_name.strip(),
        note=note.strip(),
        created_by=actor,
    )
    from apps.conversations.models import Conversation
    from apps.whatsapp.models import WhatsAppInstance

    chat_id = to_wa_chat_id(e164)
    conversations = Conversation.objects.filter(
        organization_id=actor.organization_id, wa_chat_id=chat_id, kind="private"
    )
    if create_whatsapp_chat and not conversations.exists():
        instance = (
            WhatsAppInstance.objects.filter(
                organization_id=actor.organization_id, is_active=True
            )
            .order_by("id")
            .first()
        )
        if instance:
            Conversation.objects.create(
                organization_id=actor.organization_id,
                instance=instance,
                wa_chat_id=chat_id,
                kind="private",
                contact=contact,
                title=contact.display_name,
            )
            conversations = Conversation.objects.filter(
                organization_id=actor.organization_id,
                wa_chat_id=chat_id,
                kind="private",
            )
    has_chat = conversations.exists()
    if has_chat:
        conversations.update(contact=contact, title=contact.display_name)
    ContactPhone.objects.create(
        organization_id=actor.organization_id,
        contact=contact,
        e164=e164,
        is_primary=True,
        wa_chat_id=chat_id if has_chat else None,
    )
    return contact


@transaction.atomic
def update_contact(*, actor: User, contact_id: int, display_name: str, note: str = "") -> Contact:
    if not actor.is_admin:
        raise Forbidden()
    contact = (
        Contact.objects.select_for_update()
        .filter(pk=contact_id, organization_id=actor.organization_id)
        .first()
    )
    if contact is None:
        raise NotFound()
    contact.display_name = display_name.strip()
    contact.note = note.strip()
    contact.created_by = actor  # A manually saved name has priority over WhatsApp profile names.
    contact.save(update_fields=["display_name", "note", "created_by", "updated_at"])
    from apps.conversations.models import Conversation

    Conversation.objects.filter(contact=contact).update(title=contact.display_name)
    return contact


@transaction.atomic
def contact_from_chat(*, actor: User, conversation_id: int) -> Contact:
    if not actor.is_admin:
        raise Forbidden()
    from apps.conversations.models import Conversation

    conv = (
        Conversation.objects.select_for_update()
        .filter(pk=conversation_id, organization_id=actor.organization_id)
        .first()
    )
    if conv is None:
        raise NotFound()
    if conv.kind != "private" or not conv.wa_chat_id.endswith("@c.us"):
        raise ValidationFailed(
            {"contact": [{"code": "invalid", "message": "Выберите личный чат клиента"}]}
        )
    if conv.contact_id:
        return Contact.objects.get(pk=conv.contact_id, organization_id=actor.organization_id)
    phone = normalize_phone(f"+{conv.wa_chat_id.split('@')[0]}")
    existing = ContactPhone.objects.filter(
        organization_id=actor.organization_id, e164=phone
    ).first()
    contact = (
        existing.contact
        if existing
        else create_contact(actor=actor, display_name=phone, phone=phone)
    )
    conv.contact = contact
    conv.save(update_fields=["contact", "updated_at"])
    return contact
