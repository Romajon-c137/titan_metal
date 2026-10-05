"""
Idempotency-Key для POST/PATCH.

Строгий алгоритм:
1. Заголовок отсутствует → 428 idempotency_key_required.
2. INSERT ON CONFLICT DO NOTHING по (user, key) в отдельной транзакции.
3. Если запись уже была — воспроизведение или отказ по правилам §4.3.
4. При 2xx или 4xx (кроме 5xx) сохраняем ответ и state=completed.
5. При 5xx запись удаляется, чтобы повтор был возможен.
"""

from __future__ import annotations

import hashlib
import json
import uuid
from collections.abc import Callable
from datetime import timedelta
from functools import wraps
from typing import Any

from django.db import IntegrityError, transaction
from django.utils import timezone
from rest_framework.request import Request
from rest_framework.response import Response

from .errors import Conflict, DomainError, ValidationFailed
from .models import IdempotencyRecord

HEADER = "Idempotency-Key"
TTL = timedelta(hours=24)


def canonical_json(body: Any) -> str:
    def normalize(value: Any) -> Any:
        if hasattr(value, "chunks") and hasattr(value, "size"):
            position = value.tell()
            digest = hashlib.sha256()
            try:
                value.seek(0)
                for chunk in value.chunks():
                    digest.update(chunk)
            finally:
                value.seek(position)
            return {
                "name": value.name,
                "size": value.size,
                "content_type": value.content_type,
                "sha256": digest.hexdigest(),
            }
        if hasattr(value, "lists"):
            return {key: [normalize(v) for v in values] for key, values in value.lists()}
        if isinstance(value, dict):
            return {key: normalize(v) for key, v in value.items()}
        if isinstance(value, (list, tuple)):
            return [normalize(v) for v in value]
        return value

    return json.dumps(
        normalize(body or {}), sort_keys=True, separators=(",", ":"), ensure_ascii=False
    )


def _hash(body: Any, method: str, path: str) -> str:
    payload = f"{method}|{path}|{canonical_json(body)}"
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def idempotent(view_method: Callable[..., Response]) -> Callable[..., Response]:
    """Декоратор для методов APIView. Сам view должен быть уже под аутентификацией."""

    @wraps(view_method)
    def wrapper(self: Any, request: Request, *args: Any, **kwargs: Any) -> Response:
        key = request.headers.get(HEADER, "").strip()
        if not key:
            raise DomainError(
                code="idempotency_key_required", status=428, title="Отсутствует Idempotency-Key"
            )
        try:
            uuid.UUID(key)
        except ValueError as exc:
            raise ValidationFailed(
                {HEADER: [{"code": "invalid_uuid", "message": "Ожидается UUID"}]}
            ) from exc

        rhash = _hash(request.data, request.method or "", request.path)
        now = timezone.now()
        try:
            with transaction.atomic():
                record = IdempotencyRecord.objects.create(
                    user=request.user,
                    key=key,
                    method=request.method or "",
                    path=request.path,
                    request_hash=rhash,
                    state=IdempotencyRecord.IN_PROGRESS,
                    expires_at=now + TTL,
                )
        except IntegrityError:
            existing = IdempotencyRecord.objects.get(user=request.user, key=key)
            if existing.state == IdempotencyRecord.IN_PROGRESS:
                raise Conflict("idempotency_in_progress", "Запрос выполняется")
            if existing.request_hash != rhash:
                raise ValidationFailed(
                    {
                        HEADER: [
                            {
                                "code": "reused",
                                "message": "Ключ уже был использован для другого запроса",
                            }
                        ]
                    }
                )
            body = existing.response_body
            resp = Response(body, status=existing.response_status)
            resp["Idempotent-Replayed"] = "true"
            return resp

        try:
            response = view_method(self, request, *args, **kwargs)
        except DomainError as exc:
            # 409 / 422 сохраняем (повтор даст тот же ответ).
            if 400 <= exc.status < 500:
                _finalize(record, exc.status, exc.to_body(getattr(request, "request_id", "")))
            else:
                record.delete()
            raise
        except Exception:
            record.delete()
            raise

        if 200 <= response.status_code < 500:
            _finalize(record, response.status_code, response.data)
        else:
            record.delete()
        return response

    return wrapper


def _finalize(record: IdempotencyRecord, status: int, body: Any) -> None:
    record.response_status = status
    record.response_body = body
    record.state = IdempotencyRecord.COMPLETED
    record.save(update_fields=["response_status", "response_body", "state"])
