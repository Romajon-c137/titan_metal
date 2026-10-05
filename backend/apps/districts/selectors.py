from django.db.models import QuerySet

from apps.accounts.models import User

from .models import District


def active_districts(user: User) -> QuerySet[District]:
    return District.objects.filter(organization_id=user.organization_id, is_active=True).order_by("sort_order", "name")
