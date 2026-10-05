"""
Единый формат ошибок API (RFC 9457, `application/problem+json`).

Сервисы бросают `DomainError` подклассы. HTTP-обработчик переводит их
и стандартные исключения DRF в JSON-ответ описанного вида.

См. docs/architecture/04-api-conventions.md §4.2.
"""
from __future__ import annotations

import logging
import uuid
from dataclasses import dataclass
from typing import Any

from django.conf import settings
from django.core.exceptions import PermissionDenied
from django.http import Http404
from rest_framework import exceptions as drf_exc
from rest_framework.response import Response
from rest_framework.views import exception_handler as drf_default_handler

log = logging.getLogger(__name__)

CONTENT_TYPE = "application/problem+json"


@dataclass
class DomainError(Exception):
    code: str = "internal_error"
    status: int = 500
    title: str = "Внутренняя ошибка"
    detail: str | None = None
    meta: dict[str, Any] | None = None
    errors: dict[str, list[dict[str, str]]] | None = None

    def to_body(self, request_id: str) -> dict[str, Any]:
        base_url = getattr(settings, "PUBLIC_BASE_URL", "").rstrip("/")
        return {
            "type": f"{base_url}/errors/{self.code}",
            "code": self.code,
            "title": self.title,
            "status": self.status,
            "detail": self.detail,
            "request_id": request_id,
            "errors": self.errors,
            "meta": self.meta,
        }


class NotFound(DomainError):
    def __init__(self, code: str = "not_found", title: str = "Не найдено", detail: str | None = None) -> None:
        super().__init__(code=code, status=404, title=title, detail=detail)


class Forbidden(DomainError):
    def __init__(self, code: str = "forbidden", title: str = "Действие запрещено", detail: str | None = None) -> None:
        super().__init__(code=code, status=403, title=title, detail=detail)


class Conflict(DomainError):
    def __init__(self, code: str, title: str, detail: str | None = None, meta: dict[str, Any] | None = None) -> None:
        super().__init__(code=code, status=409, title=title, detail=detail, meta=meta)


class ValidationFailed(DomainError):
    def __init__(self, errors: dict[str, list[dict[str, str]]], title: str = "Проверьте поля формы") -> None:
        super().__init__(code="validation_error", status=422, title=title, errors=errors)


class RateLimited(DomainError):
    def __init__(self, retry_after: int) -> None:
        super().__init__(code="rate_limited", status=429, title="Слишком часто", meta={"retry_after": retry_after})


class Unauthenticated(DomainError):
    def __init__(self, code: str = "not_authenticated", title: str = "Требуется вход") -> None:
        super().__init__(code=code, status=401, title=title)


class Gone(DomainError):
    def __init__(self, code: str = "otp_expired", title: str = "Просрочено", detail: str | None = None) -> None:
        super().__init__(code=code, status=410, title=title, detail=detail)


def problem_exception_handler(exc: Exception, context: dict[str, Any]) -> Response | None:  # noqa: C901
    """Единый обработчик исключений. Подключен через DRF EXCEPTION_HANDLER."""
    request = context.get("request")
    request_id = getattr(request, "request_id", None) or str(uuid.uuid4())

    def _resp(err: DomainError) -> Response:
        resp = Response(err.to_body(request_id), status=err.status, content_type=CONTENT_TYPE)
        return resp

    # 1. наши доменные ошибки
    if isinstance(exc, DomainError):
        return _resp(exc)

    # 2. drf-специфичные
    if isinstance(exc, drf_exc.ValidationError):
        errors = _drf_validation_to_errors(exc.detail)
        return _resp(ValidationFailed(errors=errors))
    if isinstance(exc, (drf_exc.NotAuthenticated, drf_exc.AuthenticationFailed)):
        code = "token_invalid" if isinstance(exc, drf_exc.AuthenticationFailed) else "not_authenticated"
        return _resp(Unauthenticated(code=code))
    if isinstance(exc, drf_exc.PermissionDenied) or isinstance(exc, PermissionDenied):
        return _resp(Forbidden())
    if isinstance(exc, (drf_exc.NotFound, Http404)):
        return _resp(NotFound())
    if isinstance(exc, drf_exc.Throttled):
        return _resp(RateLimited(retry_after=int(exc.wait or 0)))
    if isinstance(exc, drf_exc.ParseError):
        return _resp(DomainError(code="malformed_request", status=400, title="Некорректный запрос"))

    # 3. пусть drf сформирует всё что не наше, потом обернём в 500
    response = drf_default_handler(exc, context)
    if response is None:
        log.exception("unhandled exception", extra={"path": getattr(request, "path", None)})
        return _resp(DomainError())
    return response


def _drf_validation_to_errors(detail: Any) -> dict[str, list[dict[str, str]]]:
    """Приводит DRF errors к формату {field: [{code, message}]}."""
    if isinstance(detail, list):
        return {"non_field_errors": [_one(x) for x in detail]}
    if isinstance(detail, dict):
        result: dict[str, list[dict[str, str]]] = {}
        for field, value in detail.items():
            if isinstance(value, list):
                result[field] = [_one(x) for x in value]
            else:
                result[field] = [_one(value)]
        return result
    return {"non_field_errors": [_one(detail)]}


def _one(value: Any) -> dict[str, str]:
    code = getattr(value, "code", "invalid")
    return {"code": str(code), "message": str(value)}
