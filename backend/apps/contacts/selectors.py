from __future__ import annotations

from django.db.models import Q, QuerySet

from apps.accounts.models import User

from .models import Contact


def visible_contacts(user: User) -> QuerySet[Contact]:
    qs = Contact.objects.filter(organization_id=user.organization_id)
    if not user.is_admin:
        from apps.orders.models import Order

        qs = qs.filter(
            pk__in=Order.objects.filter(
                organization_id=user.organization_id,
                assignee_id=user.id,
                status="in_progress",
            ).values("contact_id")
        )
    return qs.prefetch_related("phones")


def search_contacts(user: User, query: str) -> QuerySet[Contact]:
    qs = visible_contacts(user)
    if not query:
        return qs.order_by("-created_at", "-id")
    digits = "".join(ch for ch in query if ch.isdigit())
    conditions = Q(display_name__icontains=query)
    if len(digits) >= 3:
        conditions |= Q(phones__e164__icontains=digits)
    return qs.filter(conditions).distinct().order_by("-created_at", "-id")
