"""CRM-authenticated access to the calls feed shared with the PBX staff page."""

import re

import httpx
from asgiref.sync import sync_to_async
from django.conf import settings
from django.core import signing
from django.http import StreamingHttpResponse
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.models import User
from apps.core.errors import DomainError, Forbidden, NotFound

SALT = "crm-staff-recording"
CALL_ID = re.compile(r"[0-9A-Za-z_.-]{1,80}")


def staff_headers(user):
    if not settings.PBX_STAFF_URL or not settings.PBX_STAFF_TOKEN:
        raise DomainError("pbx_unavailable", 503, "Телефония недоступна")
    if user.organization.slug != settings.PBX_STAFF_ORGANIZATION:
        raise Forbidden(title="Телефония недоступна для вашей организации")
    extension = user.pbx_extension.strip()
    if not user.is_admin and not re.fullmatch(r"[0-9]{2,8}", extension):
        raise Forbidden(title="В CRM не назначен внутренний номер АТС")
    return {
        "X-CRM-Staff-Token": settings.PBX_STAFF_TOKEN,
        "X-CRM-Staff-Extension": "" if user.is_admin else extension,
        "X-CRM-Staff-Admin": "1" if user.is_admin else "0",
        "Accept": "application/json",
    }


def check_call_id(call_id):
    if not CALL_ID.fullmatch(call_id):
        raise NotFound()


def staff_json(user, action, *, params=None, data=None):
    headers = staff_headers(user)
    try:
        kwargs = {"params": {"action": action, **(params or {})}, "headers": headers}
        with httpx.Client(timeout=15) as client:
            result = (
                client.get(settings.PBX_STAFF_URL, **kwargs)
                if data is None
                else client.post(settings.PBX_STAFF_URL, data=data, **kwargs)
            )
        if result.status_code == 403:
            raise Forbidden(title="Доступ к звонкам АТС запрещён")
        if result.status_code == 404:
            raise NotFound()
        if result.status_code in {400, 422}:
            raise DomainError("pbx_input", result.status_code, result.json()["error"])
        result.raise_for_status()
        return Response(result.json(), headers={"Cache-Control": "no-store"})
    except (httpx.HTTPError, ValueError, KeyError) as exc:
        raise DomainError("pbx_unavailable", 502, "Не удалось получить данные АТС") from exc


class StaffFeedView(APIView):
    def get(self, request):
        return staff_json(request.user, "feed", params={
            key: request.query_params[key] for key in ("from", "to") if key in request.query_params
        })


class StaffHistoryView(APIView):
    def get(self, request):
        phone = request.query_params.get("phone", "")
        if not re.fullmatch(r"\+?[0-9]{2,15}", phone):
            raise DomainError("pbx_input", 400, "Некорректный номер")
        return staff_json(request.user, "history", params={"phone": phone})


class StaffCallbackView(APIView):
    def get(self, request, call_id):
        check_call_id(call_id)
        return staff_json(request.user, "callback", params={"id": call_id})


class StaffContactView(APIView):
    def post(self, request):
        name, phone = request.data.get("name"), request.data.get("phone")
        if not isinstance(name, str) or not isinstance(phone, str):
            raise DomainError("pbx_input", 400, "Укажите имя и номер")
        return staff_json(request.user, "save-contact", data={"name": name, "phone": phone})


class StaffRecordingTicketView(APIView):
    def post(self, request, call_id):
        check_call_id(call_id)
        headers = {**staff_headers(request.user), "Range": "bytes=0-0"}
        try:
            with httpx.Client(timeout=8) as client, client.stream(
                "GET", settings.PBX_STAFF_URL,
                params={"action": "audio", "id": call_id}, headers=headers,
            ) as upstream:
                if (
                    upstream.status_code in {403, 404, 416}
                    or upstream.headers.get("Content-Length") == "0"
                ):
                    raise NotFound()
                upstream.raise_for_status()
        except httpx.HTTPError as exc:
            raise DomainError("pbx_unavailable", 502, "Не удалось проверить запись АТС") from exc
        token = signing.dumps(
            {"id": call_id, "user": request.user.pk, "version": request.user.token_version},
            salt=SALT,
        )
        url = f"{settings.PUBLIC_BASE_URL.rstrip('/')}/api/v1/calls/staff/{call_id}/audio"
        return Response({"url": f"{url}?token={token}"}, headers={"Cache-Control": "no-store"})


class StaffRecordingView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]

    def get(self, request, call_id):
        check_call_id(call_id)
        try:
            ticket = signing.loads(request.query_params.get("token", ""), salt=SALT, max_age=300)
        except signing.BadSignature as exc:
            raise Forbidden() from exc
        if ticket["id"] != call_id:
            raise Forbidden()
        user = User.objects.select_related("organization").filter(
            pk=ticket["user"], token_version=ticket["version"], is_active=True,
            organization__isnull=False,
        ).first()
        if user is None:
            raise Forbidden()
        headers = staff_headers(user)
        if "Range" in request.headers:
            headers["Range"] = request.headers["Range"]
        client = httpx.Client(timeout=20)
        try:
            upstream = client.send(client.build_request(
                "GET", settings.PBX_STAFF_URL, params={"action": "audio", "id": call_id},
                headers=headers,
            ), stream=True)
        except httpx.HTTPError as exc:
            client.close()
            raise DomainError("pbx_unavailable", 502, "Не удалось открыть запись АТС") from exc
        if upstream.status_code not in {200, 206, 416}:
            upstream.close()
            client.close()
            if upstream.status_code in {403, 404}:
                raise NotFound()
            raise DomainError("pbx_unavailable", 502, "Не удалось открыть запись АТС")

        response = StreamingHttpResponse(
            RecordingStream(client, upstream), status=upstream.status_code
        )
        for key in ("Content-Type", "Content-Range", "Accept-Ranges", "Content-Length"):
            if key in upstream.headers:
                response[key] = upstream.headers[key]
        response["Cache-Control"] = "private, no-store"
        return response


class RecordingStream:
    def __init__(self, client, upstream):
        self.client = client
        self.upstream = upstream

    async def __aiter__(self):
        chunks = self.upstream.iter_bytes(chunk_size=65536)
        read = sync_to_async(next, thread_sensitive=False)
        try:
            while chunk := await read(chunks, b""):
                yield chunk
        finally:
            await sync_to_async(self.close, thread_sensitive=False)()

    def close(self):
        self.upstream.close()
        self.client.close()
