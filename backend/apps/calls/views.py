from __future__ import annotations

import mimetypes
import re
import secrets
from datetime import datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

from django.conf import settings
from django.core import signing
from django.db.models import Q, QuerySet
from django.http import HttpResponse, StreamingHttpResponse
from django.utils.dateparse import parse_date
from rest_framework import status
from rest_framework.permissions import AllowAny
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.models import Organization
from apps.accounts.models import User
from apps.contacts.models import ContactPhone
from apps.accounts.permissions import IsAdmin
from apps.core.errors import NotFound
from apps.core.pagination import CursorPage
from apps.orders.enums import OrderStatus
from apps.orders.models import Order

from .models import Call
from .serializers import CdrImportSerializer
from .services import import_cdr_rows


def visible_calls(user) -> QuerySet[Call]:
    calls = Call.objects.filter(organization_id=user.organization_id)
    if not user.is_admin:
        calls = calls.filter(employee=user)
    return calls.select_related("employee", "contact")


def serialize_call(call: Call) -> dict:
    recording_available = bool(
        call.recording_relative_path
        and call.status == "answered"
        and call.billsec > 0
    )
    return {
        "id": call.id,
        "started_at": call.started_at.isoformat(),
        "direction": call.direction,
        "status": call.status,
        "source": call.source,
        "destination": call.destination,
        "client_phone": call.client_phone,
        "employee_extension": call.employee_extension,
        "employee": (
            {"id": call.employee_id, "full_name": call.employee.full_name, "photo": call.employee.photo}
            if call.employee_id
            else None
        ),
        "contact": (
            {"id": call.contact_id, "display_name": call.contact.display_name}
            if call.contact_id
            else None
        ),
        "duration": call.duration,
        "billsec": call.billsec,
        "recording_available": recording_available,
    }


class CallListView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def get(self, request: Request) -> Response:
        calls = visible_calls(request.user)
        direction = request.query_params.get("direction")
        call_status = request.query_params.get("status")
        query = request.query_params.get("query", "").strip()
        if direction in {"incoming", "outgoing", "internal"}:
            calls = calls.filter(direction=direction)
        if call_status in {"answered", "missed", "busy", "failed"}:
            calls = calls.filter(status=call_status)
        if query:
            conditions = (
                Q(source__icontains=query)
                | Q(destination__icontains=query)
                | Q(contact__display_name__icontains=query)
                | Q(employee__full_name__icontains=query)
            )
            digits = re.sub(r"\D", "", query)
            if digits:
                conditions |= Q(client_phone__icontains=digits)
            calls = calls.filter(conditions)
        date_from = parse_date(request.query_params.get("from", ""))
        date_to = parse_date(request.query_params.get("to", ""))
        pbx_timezone = ZoneInfo(settings.PBX_TIME_ZONE)
        if date_from:
            calls = calls.filter(
                started_at__gte=datetime.combine(date_from, time.min, pbx_timezone)
            )
        if date_to:
            calls = calls.filter(
                started_at__lt=datetime.combine(
                    date_to + timedelta(days=1), time.min, pbx_timezone
                )
            )
        calls = calls.order_by("-started_at", "-id")
        paginator = CursorPage()
        paginator.ordering = ("-started_at", "-id")
        page = paginator.paginate_queryset(calls, request)
        return paginator.get_paginated_response([serialize_call(call) for call in page])


class CallDetailView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def get(self, request: Request, pk: int) -> Response:
        call = visible_calls(request.user).filter(pk=pk).first()
        if call is None:
            raise NotFound()
        return Response(serialize_call(call))


def _file_chunks(path: Path, start: int, length: int, chunk_size: int = 64 * 1024):
    with path.open("rb") as source:
        source.seek(start)
        remaining = length
        while remaining:
            chunk = source.read(min(chunk_size, remaining))
            if not chunk:
                break
            remaining -= len(chunk)
            yield chunk


class CallRecordingView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]

    def get(self, request: Request, pk: int):
        token = request.query_params.get("token", "")
        try:
            payload = signing.loads(token, salt="pbx-call-recording", max_age=300)
        except signing.BadSignature:
            return Response(status=status.HTTP_403_FORBIDDEN)
        if payload.get("call_id") != pk:
            return Response(status=status.HTTP_403_FORBIDDEN)
        user = User.objects.filter(
            pk=payload.get("user_id"),
            token_version=payload.get("token_version"),
            is_active=True,
        ).first()
        if user is None:
            return Response(status=status.HTTP_403_FORBIDDEN)
        call = visible_calls(user).filter(pk=pk).first()
        if (
            call is None
            or not call.recording_relative_path
            or call.status != "answered"
            or call.billsec <= 0
        ):
            raise NotFound()
        root = Path(settings.PBX_RECORDINGS_ROOT).resolve()
        path = (root / call.recording_relative_path).resolve()
        if not path.is_relative_to(root) or not path.is_file():
            raise NotFound()
        size = path.stat().st_size
        start, end = 0, size - 1
        response_status = status.HTTP_200_OK
        range_header = request.headers.get("Range", "")
        match = re.fullmatch(r"bytes=(\d*)-(\d*)", range_header)
        if match:
            if match.group(1):
                start = int(match.group(1))
                end = min(int(match.group(2) or end), end)
            elif match.group(2):
                start = max(0, size - int(match.group(2)))
            if start > end or start >= size:
                response = HttpResponse(
                    status=status.HTTP_416_REQUESTED_RANGE_NOT_SATISFIABLE
                )
                response["Content-Range"] = f"bytes */{size}"
                response["Accept-Ranges"] = "bytes"
                return response
            response_status = status.HTTP_206_PARTIAL_CONTENT
        length = end - start + 1
        response = StreamingHttpResponse(
            _file_chunks(path, start, length),
            status=response_status,
            content_type=mimetypes.guess_type(path.name)[0] or "audio/wav",
        )
        response["Accept-Ranges"] = "bytes"
        response["Content-Length"] = str(length)
        response["Content-Disposition"] = 'inline; filename="call-recording.wav"'
        if response_status == status.HTTP_206_PARTIAL_CONTENT:
            response["Content-Range"] = f"bytes {start}-{end}/{size}"
        return response


class CallRecordingTicketView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def post(self, request: Request, pk: int) -> Response:
        call = visible_calls(request.user).filter(pk=pk).first()
        if (
            call is None
            or not call.recording_relative_path
            or call.status != "answered"
            or call.billsec <= 0
        ):
            raise NotFound()
        token = signing.dumps(
            {
                "call_id": call.id,
                "user_id": request.user.id,
                "token_version": request.user.token_version,
            },
            salt="pbx-call-recording",
            compress=True,
        )
        return Response(
            {
                "url": f"{settings.PUBLIC_BASE_URL.rstrip('/')}/api/v1/calls/{call.id}/recording?token={token}",
                "expires_in": 300,
            }
        )


class InternalCdrImportView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]

    def post(self, request: Request) -> Response:
        expected = settings.PBX_IMPORT_TOKEN
        supplied = request.headers.get("X-PBX-Import-Token", "")
        if not expected or not secrets.compare_digest(expected, supplied):
            return Response(status=status.HTTP_403_FORBIDDEN)
        payload = CdrImportSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        organization = Organization.objects.filter(
            slug=payload.validated_data["organization_slug"]
        ).first()
        if organization is None:
            raise NotFound()
        count = import_cdr_rows(
            organization=organization, rows=payload.validated_data["rows"]
        )
        return Response({"imported": count})


class InternalPbxRoutesView(APIView):
    """Desired CRM-owned inbound routes for active orders."""

    authentication_classes = []
    permission_classes = [AllowAny]

    def get(self, request: Request) -> Response:
        expected = settings.PBX_IMPORT_TOKEN
        supplied = request.headers.get("X-PBX-Import-Token", "")
        if not expected or not secrets.compare_digest(expected, supplied):
            return Response(status=status.HTTP_403_FORBIDDEN)
        organization = Organization.objects.filter(
            slug=request.query_params.get("organization_slug", "")
        ).first()
        if organization is None:
            raise NotFound()

        active = list(
            Order.objects.filter(
                organization=organization,
                status=OrderStatus.IN_PROGRESS,
                assignee__is_active=True,
            )
            .exclude(assignee__pbx_extension="")
            .values("contact_id", "assignee__pbx_extension")
        )
        extensions_by_contact: dict[int, set[str]] = {}
        for row in active:
            extension = row["assignee__pbx_extension"].strip()
            if re.fullmatch(r"20[1-9]|210", extension):
                extensions_by_contact.setdefault(row["contact_id"], set()).add(extension)

        conflicts = sorted(
            contact_id
            for contact_id, extensions in extensions_by_contact.items()
            if len(extensions) > 1
        )
        if conflicts:
            return Response(
                {"code": "ambiguous_active_routes", "contact_ids": conflicts},
                status=status.HTTP_409_CONFLICT,
            )

        routes = []
        phones = ContactPhone.objects.filter(
            organization=organization,
            contact_id__in=extensions_by_contact,
        ).order_by("e164", "id")
        for phone in phones:
            digits = re.sub(r"\D", "", phone.e164)
            if digits:
                routes.append(
                    {
                        "phone": digits,
                        "extension": next(iter(extensions_by_contact[phone.contact_id])),
                    }
                )
        return Response({"routes": routes})

