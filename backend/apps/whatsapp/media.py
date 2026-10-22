"""Short-lived public download tickets used by Wazzup to fetch outgoing media."""

from __future__ import annotations

from pathlib import Path

from django.conf import settings
from django.core import signing
from django.http import FileResponse, Http404, HttpRequest, HttpResponse
from django.urls import reverse
from django.views import View

from apps.conversations.models import Message


def build_wazzup_media_url(message: Message) -> str:
    local_url = (message.payload or {}).get("local_media_url", "")
    filename = Path(local_url).name
    token = signing.dumps(
        {"message_id": message.id, "filename": filename}, salt="wazzup-media"
    )
    path = reverse("v1:wazzup-media", kwargs={"message_id": message.id, "filename": filename})
    return f"{settings.PUBLIC_BASE_URL.rstrip('/')}{path}?token={token}"


class WazzupMediaView(View):
    def get(self, request: HttpRequest, message_id: int, filename: str) -> HttpResponse:
        try:
            claims = signing.loads(
                request.GET.get("token", ""), salt="wazzup-media", max_age=600
            )
        except signing.BadSignature as exc:
            raise Http404 from exc
        if claims != {"message_id": message_id, "filename": filename}:
            raise Http404
        message = Message.objects.filter(pk=message_id).only("payload", "type").first()
        local_url = (message.payload or {}).get("local_media_url", "") if message else ""
        root = Path(settings.MEDIA_ROOT).resolve()
        path = (root / local_url.removeprefix("/media/")).resolve()
        if Path(local_url).name != filename or not path.is_relative_to(root) or not path.is_file():
            raise Http404
        payload = message.payload or {}
        content_type = (
            "audio/ogg"
            if message.type == "voice"
            else (payload.get("mime_type") or "application/octet-stream").split(";", 1)[0]
        )
        download_name = payload.get("file_name") or filename
        return FileResponse(
            path.open("rb"),
            as_attachment=True,
            filename=download_name,
            content_type=content_type,
        )
