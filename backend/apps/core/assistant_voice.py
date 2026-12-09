import logging
import re
import secrets
import time

import httpx
from django.conf import settings
from rest_framework import serializers
from rest_framework.parsers import JSONParser
from rest_framework.permissions import AllowAny
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.enums import Role
from apps.accounts.models import User

from .assistant_chat import CHAT_INSTRUCTIONS
from .assistant_orders import answer_with_crm
from .errors import DomainError, Forbidden

logger = logging.getLogger(__name__)


class VoiceQuestion(serializers.Serializer):
    conversation_id = serializers.RegexField(r"\Aconv_[A-Za-z0-9]+\Z", max_length=100)
    question = serializers.CharField(max_length=1000)


def _require_phone_call(conversation_id):
    url = f"https://api.elevenlabs.io/v1/convai/conversations/{conversation_id}"
    with httpx.Client(
        headers={"xi-api-key": settings.ASSISTANT_VOICE_ELEVEN_KEY},
        timeout=httpx.Timeout(5, connect=3),
    ) as client:
        for attempt in range(2):
            try:
                response = client.get(url)
                if response.status_code == 404:
                    raise Forbidden()
                response.raise_for_status()
                data = response.json()
                break
            except (httpx.HTTPError, ValueError) as exc:
                retryable = isinstance(exc, httpx.TransportError) or (
                    isinstance(exc, httpx.HTTPStatusError)
                    and (exc.response.status_code == 429 or exc.response.status_code >= 500)
                )
                if attempt or not retryable:
                    logger.warning("ElevenLabs voice verification failed: %s", type(exc).__name__)
                    raise DomainError(
                        "assistant_voice_verification", 502, "Не удалось подтвердить звонок",
                    ) from exc

    metadata = data.get("metadata") or {}
    call = metadata.get("phone_call") or {}
    started = metadata.get("start_time_unix_secs") or 0
    if (
        data.get("agent_id") != settings.ASSISTANT_VOICE_AGENT_ID
        or data.get("status") != "in-progress"
        or metadata.get("conversation_initiation_source") != "sip_trunk"
        or call.get("phone_number_id") != settings.ASSISTANT_VOICE_PHONE_ID
        or call.get("direction") != "inbound"
        or call.get("external_number") != settings.ASSISTANT_VOICE_EXTENSION
        or not -10 <= time.time() - started <= 145
    ):
        raise Forbidden()


class AssistantVoiceView(APIView):
    authentication_classes = []
    permission_classes = [AllowAny]
    parser_classes = [JSONParser]

    def post(self, request):
        expected = settings.ASSISTANT_VOICE_TOKEN
        supplied = request.headers.get("X-CRM-Voice-Token", "")
        if not expected or not secrets.compare_digest(expected.encode(), supplied.encode()):
            raise Forbidden()
        if not all((settings.ASSISTANT_VOICE_ELEVEN_KEY, settings.ASSISTANT_VOICE_AGENT_ID,
                    settings.ASSISTANT_VOICE_PHONE_ID, settings.ASSISTANT_VOICE_EXTENSION,
                    settings.ASSISTANT_VOICE_ORGANIZATION)):
            raise Forbidden()

        params = VoiceQuestion(data=request.data)
        params.is_valid(raise_exception=True)
        values = params.validated_data
        _require_phone_call(values["conversation_id"])
        user = User.objects.filter(
            organization_id=settings.ASSISTANT_VOICE_ORGANIZATION, role=Role.ADMIN, is_active=True,
        ).order_by("pk").first()
        if user is None:
            raise Forbidden()
        instructions = (
            f"{CHAT_INSTRUCTIONS}\nОтвет будет прочитан вслух. "
            "Дай главное в одном-двух предложениях без Markdown и таблиц."
        )
        answer = answer_with_crm(user, instructions, [{"role": "user", "content": values["question"]}])
        return Response({"answer": re.sub(r"[*_`]", "", answer)})
