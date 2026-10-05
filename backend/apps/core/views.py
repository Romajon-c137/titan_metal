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
