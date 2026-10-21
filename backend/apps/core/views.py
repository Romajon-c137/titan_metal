"""Служебные эндпоинты /healthz, /readyz."""

from __future__ import annotations

import posixpath

from django.core.exceptions import PermissionDenied
from django.db import OperationalError, connection
from django.http import JsonResponse
from django.views.decorators.cache import never_cache
from django.views.decorators.csrf import csrf_exempt
from django.views.decorators.http import require_GET
from django.views.static import serve


def media_without_chats(request, path: str, document_root: str):
    if posixpath.normpath(path).lstrip("/").startswith("chats/"):
        raise PermissionDenied()
    if posixpath.normpath(path).lstrip("/").startswith("orders/"):
        from django.core import signing
        from apps.accounts.models import User
        from apps.orders.models_attachments import OrderAttachment
        from apps.orders.policy import access_level
        try:
            ticket = signing.loads(request.GET.get("token", ""), salt="order-media", max_age=3600)
            user = User.objects.get(pk=ticket["user_id"], is_active=True)
            att = OrderAttachment.objects.select_related("order").get(pk=ticket["attachment_id"])
            allowed_paths = {att.file.name, att.thumbnail.removeprefix("/media/")}
            if (user.token_version != ticket["token_version"]
                    or user.organization_id != att.organization_id
                    or access_level(user, att.order) != "full"
                    or path not in allowed_paths):
                raise PermissionDenied()
        except (signing.BadSignature, KeyError, TypeError, User.DoesNotExist,
                OrderAttachment.DoesNotExist) as exc:
            raise PermissionDenied() from exc
        response = serve(request, path, document_root=document_root)
        response["Cache-Control"] = "no-store, private"
        return response
    return serve(request, path, document_root=document_root)


@require_GET
@never_cache
@csrf_exempt
def healthz(_request: object) -> JsonResponse:
    return JsonResponse({"status": "ok"})


@require_GET
@never_cache
@csrf_exempt
def readyz(_request: object) -> JsonResponse:
    checks: dict[str, str] = {}
    status = "ok"
    try:
        with connection.cursor() as cur:
            cur.execute("SELECT 1")
            cur.fetchone()
        checks["db"] = "ok"
    except OperationalError as exc:
        checks["db"] = f"error: {exc}"
        status = "degraded"
    try:
        from django.core.cache import cache

        cache.set("readyz", "1", 5)
        checks["cache"] = "ok" if cache.get("readyz") == "1" else "error"
    except Exception as exc:  # noqa: BLE001
        checks["cache"] = f"error: {exc}"
        status = "degraded"
    return JsonResponse({"status": status, "checks": checks}, status=200 if status == "ok" else 503)
