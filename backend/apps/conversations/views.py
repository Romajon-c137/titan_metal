from __future__ import annotations

import mimetypes

from django.db.models import Q
from django.db.models.functions import Coalesce
from django.http import FileResponse
from rest_framework.parsers import JSONParser, MultiPartParser
from rest_framework.permissions import AllowAny
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.core.errors import ValidationFailed
from apps.core.idempotency import idempotent

from . import services
from .selectors import conversation_list, messages_for, latest_location
from .serializers import ConversationSerializer, MessageSerializer, SendMessageSerializer


class ConversationCallTargetView(APIView):
    def _conversation_phone(self, request: Request, pk: int) -> str:
        from .policy import visible_conversations
        from apps.core.errors import NotFound
        from apps.core.phones import normalize_phone

        conversation = visible_conversations(request.user).filter(pk=pk).first()
        if conversation is None:
            raise NotFound()
        if conversation.kind != "private" or not conversation.wa_chat_id.endswith("@c.us"):
            raise ValidationFailed({"conversation": [{"code": "not_callable", "message": "Звонок доступен только в личном чате клиента"}]})
        return normalize_phone("+" + conversation.wa_chat_id.split("@")[0])

    def get(self, request: Request, pk: int) -> Response:
        phone = self._conversation_phone(request, pk)
        callback = bool(request.user.pbx_extension.strip())
        response = Response({
            "mode": "pbx_callback" if callback else "zoiper",
            "phone": "" if callback else phone,
        })
        response["Cache-Control"] = "no-store, private"
        return response

    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        from apps.calls.click_to_call import enqueue_callback

        extension = request.user.pbx_extension.strip()
        if not extension:
            return self.get(request, pk)
        phone = self._conversation_phone(request, pk)
        try:
            call_id = enqueue_callback(extension=extension, phone=phone)
        except (ValueError, RuntimeError) as exc:
            raise ValidationFailed({"call": [{"code": "pbx_unavailable", "message": str(exc)}]}) from exc
        response = Response({"mode": "pbx_callback", "status": "queued", "call_id": call_id}, status=202)
        response["Cache-Control"] = "no-store, private"
        return response


class ConversationLocationView(APIView):
    def get(self, request: Request, pk: int) -> Response:
        location = latest_location(request.user, pk)
        return Response(
            {
                "location": MessageSerializer(location, context={"request": request}).data
                if location
                else None
            }
        )


class ConversationContactView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        from apps.contacts.services import contact_from_chat
        from apps.contacts.serializers import ContactSerializer

        contact = contact_from_chat(actor=request.user, conversation_id=pk)
        return Response(ContactSerializer(contact, context={"request": request}).data)


class ConversationListView(APIView):
    def get(self, request: Request) -> Response:
        qs = conversation_list(request.user)
        return Response(
            {
                "results": ConversationSerializer(qs, many=True, context={"request": request}).data,
                "next_cursor": None,
                "has_more": False,
            }
        )


class ConversationDetailView(APIView):
    def delete(self, request: Request, pk: int) -> Response:
        services.archive_conversation(actor=request.user, conversation_id=pk)
        return Response(status=204)


class ChatMediaView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def get(self, request: Request, pk: int, filename: str):
        path = services.chat_media_path(
            conversation_id=pk, filename=filename, token=request.query_params.get("token", "")
        )
        return FileResponse(
            path.open("rb"),
            content_type=mimetypes.guess_type(path.name)[0] or "application/octet-stream",
        )


class MessagesView(APIView):
    parser_classes = (JSONParser, MultiPartParser)

    def get(self, request: Request, pk: int) -> Response:
        qs = messages_for(request.user, pk).annotate(
            message_time=Coalesce("provider_timestamp", "created_at")
        )
        before_id = request.query_params.get("before_id")
        if before_id is not None:
            if not before_id.isascii() or not before_id.isdecimal() or len(before_id) > 19:
                raise ValidationFailed(
                    {"before_id": [{"code": "invalid", "message": "Неверный курсор истории"}]}
                )
            before_id = int(before_id)
            anchor = qs.filter(pk=before_id).values_list("message_time", flat=True).first()
            if anchor is None:
                return Response({"results": [], "next_before_id": None})
            qs = qs.filter(Q(message_time__lt=anchor) | Q(message_time=anchor, pk__lt=before_id))
        page = list(qs[:201])
        results = page[:200]
        return Response(
            {
                "results": MessageSerializer(results, many=True, context={"request": request}).data,
                "next_before_id": results[-1].pk if len(page) > 200 else None,
            }
        )

    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        # multipart с файлом
        if "file" in request.FILES:
            file = request.FILES["file"]
            caption = request.data.get("caption", "")
            msg = services.send_file(
                actor=request.user,
                conversation_id=pk,
                file=file,
                caption=caption,
                voice=request.data.get("voice") == "true",
            )
            return Response(MessageSerializer(msg, context={"request": request}).data, status=201)

        payload = SendMessageSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        d = payload.validated_data
        if any(d.get(key) for key in ("contact_id", "poll_question", "forward_message_id")):
            msg = services.send_structured(actor=request.user, conversation_id=pk, data=d)
            return Response(MessageSerializer(msg, context={"request": request}).data, status=201)

        if d.get("latitude") is not None and d.get("longitude") is not None:
            msg = services.send_location(
                actor=request.user,
                conversation_id=pk,
                latitude=d["latitude"],
                longitude=d["longitude"],
                name=d.get("location_name", ""),
                client_message_id=d.get("client_message_id"),
            )
            return Response(MessageSerializer(msg, context={"request": request}).data, status=201)

        text = d.get("text", "").strip()
        if not text:
            raise ValidationFailed({"text": [{"code": "required", "message": "Пусто"}]})
        msg = services.send_text(
            actor=request.user,
            conversation_id=pk,
            text=text,
            client_message_id=d.get("client_message_id"),
            quoted_message_id=d.get("quoted_message_id"),
        )
        return Response(MessageSerializer(msg, context={"request": request}).data, status=201)


class ReadView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        services.mark_read(actor=request.user, conversation_id=pk)
        return Response(status=204)


class MessageActionView(APIView):
    @idempotent
    def post(self, request: Request, pk: int, message_id: int, action: str) -> Response:
        payload = SendMessageSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        msg = services.request_message_action(
            actor=request.user,
            conversation_id=pk,
            message_id=message_id,
            action=action,
            text=payload.validated_data.get("text", ""),
        )
        return Response(MessageSerializer(msg, context={"request": request}).data, status=202)
