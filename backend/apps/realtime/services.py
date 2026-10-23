"""emit — transactional outbox для realtime-событий (06-realtime §6.1)."""
from __future__ import annotations

import logging
from typing import Iterable

from asgiref.sync import async_to_sync
from channels.layers import get_channel_layer
from django.db import connection, transaction

from apps.core.counters import OrganizationCounter, next_value

from .models import Event

log = logging.getLogger(__name__)


def emit(
    *,
    organization_id: int,
    type: str,  # noqa: A002 — совпадает с API
    data: dict,
    to_all: bool = False,
    to_admins: bool = False,
    to_user_ids: Iterable[int] = (),
) -> Event:
    if not connection.in_atomic_block:
        raise RuntimeError("emit() must be called inside transaction.atomic()")
    seq = next_value(organization_id, OrganizationCounter.EVENT_SEQ)
    event = Event.objects.create(
        organization_id=organization_id,
        seq=seq,
        type=type,
        to_all=to_all,
        to_admins=to_admins,
        to_user_ids=list(dict.fromkeys(uid for uid in to_user_ids if uid is not None)),
        data=data,
    )
    transaction.on_commit(lambda ev=event: broadcast(ev.id))
    return event


def broadcast(event_id: int) -> None:
    event = Event.objects.filter(pk=event_id).first()
    if event is None:
        return
    layer = get_channel_layer()
    if layer is None:
        log.warning("channel layer unavailable for event id=%s", event_id)
        return
    async_to_sync(layer.group_send)(
        f"org.{event.organization_id}",
        {
            "type": "realtime.event",
            "event": serialize_event(event),
            "to_all": event.to_all,
            "to_admins": event.to_admins,
            "to_user_ids": event.to_user_ids,
        },
    )


def serialize_event(event: Event) -> dict:
    return {
        "seq": event.seq,
        "type": event.type,
        "data": event.data,
        "created_at": event.created_at.isoformat(),
    }
