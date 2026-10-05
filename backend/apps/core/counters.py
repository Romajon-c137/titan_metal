"""Монотонные счётчики организации (01-system §1.5)."""
from __future__ import annotations

from django.db import connection, transaction

from .models import OrganizationCounter


def next_value(organization_id: int, key: str) -> int:
    """
    Возвращает следующее значение счётчика внутри активной транзакции.

    Вызывать ТОЛЬКО внутри transaction.atomic() — иначе теряется гарантия,
    что порядок commit совпадает с порядком выданных значений.
    """
    if not connection.in_atomic_block:
        raise RuntimeError("counters.next_value must be called inside transaction.atomic()")

    row = (
        OrganizationCounter.objects.select_for_update()
        .filter(organization_id=organization_id, key=key)
        .first()
    )
    if row is None:
        with transaction.atomic():
            OrganizationCounter.objects.get_or_create(
                organization_id=organization_id, key=key, defaults={"value": _initial(key)}
            )
        row = OrganizationCounter.objects.select_for_update().get(
            organization_id=organization_id, key=key
        )
    row.value += 1
    row.save(update_fields=["value"])
    return row.value


def _initial(key: str) -> int:
    from django.conf import settings

    if key == OrganizationCounter.ORDER_NUMBER:
        return int(getattr(settings, "ORDER_NUMBER_START", 1000)) - 1
    return 0
