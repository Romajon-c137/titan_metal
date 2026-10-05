"""Аудитория событий заказов (03-orders §3.6)."""
from __future__ import annotations

from .enums import OrderStatus
from .models import Order


def audience_for(order: Order, before_status: str, prev_assignee_id: int | None) -> dict:
    """Возвращает kwargs для realtime.emit()."""
    if before_status == OrderStatus.NEW or order.status == OrderStatus.NEW:
        return {"to_all": True}
    ids = [uid for uid in (order.assignee_id, prev_assignee_id) if uid is not None]
    # уникальные, порядок не важен
    return {"to_admins": True, "to_user_ids": list(dict.fromkeys(ids))}
