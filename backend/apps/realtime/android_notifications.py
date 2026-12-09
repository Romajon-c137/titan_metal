from __future__ import annotations

import hashlib
import secrets
from datetime import timedelta
from uuid import UUID

from django.core import signing
from django.db.models import Q
from django.utils import timezone
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.models import Device
from apps.conversations.models import Message
from apps.conversations.policy import visible_conversations
from apps.orders.models import Order, OrderRequest
from apps.orders.policy import access_level

from .models import Event

SALT = "android-notification-feed"
TOKEN_AGE = 90 * 24 * 60 * 60
PAGE_SIZE = 100

ORDER_TITLES = {
    "order.created": "Новый заказ",
    "order.assigned": "Вам назначен заказ",
    "order.submitted": "Заказ ждёт проверки",
    "order.approved": "Заказ завершён",
    "order.returned": "Заказ возвращён на доработку",
    "order.cancelled": "Заказ отменён",
}
REQUEST_TITLES = {
    "approved": "Запрос одобрен",
    "rejected": "Запрос отклонён",
    "expired": "Срок действия запроса истёк",
}
EVENT_TYPES = {*ORDER_TITLES, "message.created", "order_request.created", "order_request.resolved"}


def _digest(token):
    return hashlib.sha256(token.encode()).hexdigest()


class AndroidNotificationRegistrationView(APIView):
    def post(self, request):
        try:
            device_id = UUID(str(request.auth.get("device_id")))
        except (AttributeError, ValueError):
            return Response(status=403)
        device = Device.objects.filter(
            user=request.user,
            device_id=device_id,
            verified_at__isnull=False,
            revoked_at__isnull=True,
        ).first()
        if device is None:
            return Response(status=403)
        token = signing.dumps(
            {"device": device.pk, "version": request.user.token_version,
             "nonce": secrets.token_urlsafe(32)},
            salt=SALT,
        )
        device.push_token = _digest(token)
        device.save(update_fields=["push_token"])
        cursor = (
            Event.objects.filter(organization_id=request.user.organization_id)
            .order_by("-seq").values_list("seq", flat=True).first() or 0
        )
        return Response({"token": token, "cursor": cursor}, headers={"Cache-Control": "no-store"})


class AndroidNotificationFeedView(APIView):
    authentication_classes = ()
    permission_classes = (AllowAny,)

    def get(self, request):
        token = request.headers.get("Authorization", "").removeprefix("Bearer ")
        try:
            claims = signing.loads(token, salt=SALT, max_age=TOKEN_AGE)
        except signing.BadSignature:
            return Response(status=401)
        device = Device.objects.select_related("user").filter(
            pk=claims["device"],
            user__is_active=True,
            user__token_version=claims["version"],
            verified_at__isnull=False,
            revoked_at__isnull=True,
        ).first()
        if device is None or not secrets.compare_digest(device.push_token, _digest(token)):
            return Response(status=401)
        raw_cursor = request.query_params.get("after", "0")
        if not raw_cursor.isascii() or not raw_cursor.isdecimal() or len(raw_cursor) > 18:
            return Response(status=400)
        cursor = int(raw_cursor)
        user = device.user
        audience = Q(to_all=True) | Q(to_user_ids__contains=[user.pk])
        if user.is_admin:
            audience |= Q(to_admins=True)
        rows = list(
            Event.objects.filter(
                audience,
                organization_id=user.organization_id,
                seq__gt=cursor,
                type__in=EVENT_TYPES,
                created_at__gte=timezone.now() - timedelta(days=1),
            ).order_by("seq")[:PAGE_SIZE + 1]
        )
        page = rows[:PAGE_SIZE]
        return Response(
            {
                "results": _notifications(user, page),
                "cursor": page[-1].seq if page else cursor,
                "has_more": len(rows) > PAGE_SIZE,
            },
            headers={"Cache-Control": "no-store"},
        )


def _notifications(user, events):
    message_ids = {e.data.get("message_id") for e in events if e.type == "message.created"}
    messages = {
        message.pk: message
        for message in Message.objects.filter(
            pk__in=message_ids,
            direction=Message.IN,
            deleted_at__isnull=True,
            conversation_id__in=visible_conversations(user).values("pk"),
        )
    } if message_ids else {}
    orders = Order.objects.in_bulk(
        {e.data.get("order_id") for e in events if e.type in ORDER_TITLES} - {None}
    )
    requests = OrderRequest.objects.in_bulk(
        {e.data.get("request_id") for e in events if e.type.startswith("order_request.")} - {None}
    )
    results = []
    for event in events:
        data = event.data
        if data.get("actor_id") == user.pk:
            continue
        if event.type == "message.created":
            msg = messages.get(data.get("message_id"))
            if msg is None or user.pk in (msg.payload or {}).get("hidden_user_ids", []):
                continue
            if msg.type == "call" and (msg.payload or {}).get("call_status") != "missed":
                continue
            title = "Пропущенный звонок" if msg.type == "call" else "Новое сообщение"
            route = f"/chats/{msg.conversation_id}"
        elif event.type in ORDER_TITLES:
            order = orders.get(data.get("order_id"))
            if order is None or order.organization_id != user.organization_id or not access_level(user, order):
                continue
            if event.type == "order.created" and order.created_by_id == user.pk:
                continue
            if event.type == "order.assigned" and order.assignee_id != user.pk:
                continue
            if event.type == "order.submitted" and not user.is_admin:
                continue
            title = f"{ORDER_TITLES[event.type]} №{order.number}"
            route = f"/orders/{order.pk}"
        else:
            req = requests.get(data.get("request_id"))
            if req is None or req.organization_id != user.organization_id:
                continue
            if event.type == "order_request.created":
                if not user.is_admin or req.author_id == user.pk or req.status != "pending":
                    continue
                title = "Новый запрос по заказу"
            else:
                title = REQUEST_TITLES.get(data.get("status"))
                if req.author_id != user.pk or title is None:
                    continue
            route = f"/requests/{req.pk}"
        results.append({"id": event.seq, "title": title, "route": route})
    return results
