from __future__ import annotations

from urllib.parse import parse_qs

from channels.db import database_sync_to_async
from channels.generic.websocket import AsyncJsonWebsocketConsumer
from django.core.cache import cache

from .models import Event
from .services import serialize_event


class RealtimeConsumer(AsyncJsonWebsocketConsumer):
    async def connect(self):
        query = parse_qs(self.scope.get("query_string", b"").decode())
        ticket = (query.get("ticket") or [""])[0]
        identity = await self._consume_ticket(ticket)
        if not identity:
            await self.close(code=4401)
            return

        self.user_id = int(identity["user_id"])
        self.organization_id = int(identity["organization_id"])
        self.is_admin = bool(identity["is_admin"])
        self.group_name = f"org.{self.organization_id}"
        await self.channel_layer.group_add(self.group_name, self.channel_name)
        await self.accept()

        since_raw = (query.get("since") or [""])[0]
        since = int(since_raw) if since_raw.isdigit() else None
        events, latest_seq, truncated = await self._replay(since)
        await self.send_json(
            {
                "type": "realtime.ready",
                "latest_seq": latest_seq,
                "replayed": len(events),
                "truncated": truncated,
            }
        )
        for event in events:
            await self.send_json(event)

    async def disconnect(self, close_code):
        if hasattr(self, "group_name"):
            await self.channel_layer.group_discard(self.group_name, self.channel_name)

    async def realtime_event(self, message):
        if self._allowed(message):
            await self.send_json(message["event"])

    def _allowed(self, message) -> bool:
        return bool(
            message.get("to_all")
            or (message.get("to_admins") and self.is_admin)
            or self.user_id in message.get("to_user_ids", [])
        )

    @database_sync_to_async
    def _consume_ticket(self, ticket: str):
        if not ticket:
            return None
        key = f"realtime:ticket:{ticket}"
        identity = cache.get(key)
        if not identity:
            return None
        # Only one concurrent handshake may claim a ticket.
        if not cache.add(f"{key}:used", True, timeout=60):
            return None
        cache.delete(key)
        return identity

    @database_sync_to_async
    def _replay(self, since: int | None):
        latest = (
            Event.objects.filter(organization_id=self.organization_id)
            .order_by("-seq")
            .values_list("seq", flat=True)
            .first()
            or 0
        )
        qs = Event.objects.none()
        if since is not None:
            qs = Event.objects.filter(
                organization_id=self.organization_id, seq__gt=since, seq__lte=latest
            ).order_by("seq")
        if not self.is_admin:
            from django.db.models import Q

            qs = qs.filter(Q(to_all=True) | Q(to_user_ids__contains=[self.user_id]))
        rows = list(qs[:501])
        truncated = len(rows) > 500
        rows = rows[:500]
        return [serialize_event(event) for event in rows], latest, truncated
