from __future__ import annotations

import secrets

from django.core.cache import cache
from rest_framework.response import Response
from rest_framework.views import APIView

from .models import Event


class RealtimeTicketView(APIView):
    """Issue a short-lived, single-use credential for a WebSocket handshake."""

    def post(self, request):
        ticket = secrets.token_urlsafe(32)
        cache.set(
            f"realtime:ticket:{ticket}",
            {
                "user_id": request.user.id,
                "organization_id": request.user.organization_id,
                "is_admin": request.user.is_admin,
            },
            timeout=60,
        )
        latest_seq = (
            Event.objects.filter(organization_id=request.user.organization_id)
            .order_by("-seq")
            .values_list("seq", flat=True)
            .first()
            or 0
        )
        return Response({"ticket": ticket, "expires_in": 60, "latest_seq": latest_seq})
