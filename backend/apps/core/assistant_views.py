from datetime import timedelta

from rest_framework import serializers
from rest_framework.parsers import JSONParser, MultiPartParser
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.permissions import IsAdmin
from . import assistant, assistant_chat
from .idempotency import idempotent


class ReportParameters(serializers.Serializer):
    start = serializers.DateField()
    end = serializers.DateField()
    focus = serializers.CharField(max_length=480, allow_blank=True, required=False)

    def validate(self, data):
        if not timedelta(0) <= data["end"] - data["start"] <= timedelta(days=365):
            raise serializers.ValidationError({"end": "Выберите период до 366 дней"})
        return data


class AssistantView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]


class AssistantUsageView(AssistantView):
    def get(self, request):
        return Response(assistant.usage_status())


class AssistantCompletedReportView(AssistantView):
    def get(self, request):
        params = ReportParameters(data=request.query_params)
        params.is_valid(raise_exception=True)
        values = params.validated_data
        return Response(assistant.completed_report(request.user, values["start"], values["end"]))

    @idempotent
    def post(self, request):
        params = ReportParameters(data=request.data)
        params.is_valid(raise_exception=True)
        values = params.validated_data
        return Response(assistant.completed_report(
            request.user, values["start"], values["end"], focus=values.get("focus", ""),
        ))


class AssistantOrderDraftView(AssistantView):
    @idempotent
    def post(self, request, pk):
        return Response(assistant.order_draft(request.user, pk))


class ChatInput(serializers.Serializer):
    revision = serializers.IntegerField(min_value=0)
    text = serializers.CharField(max_length=2000, required=False)
    audio = serializers.FileField(required=False)

    def validate(self, data):
        if ("text" in data) == ("audio" in data):
            raise serializers.ValidationError("Отправьте текст или голосовое сообщение")
        return data


class AssistantChatView(AssistantView):
    parser_classes = [JSONParser, MultiPartParser]

    def get(self, request):
        return Response(assistant_chat.history(request.user))

    def post(self, request):
        params = ChatInput(data=request.data)
        params.is_valid(raise_exception=True)
        values = params.validated_data
        return Response(assistant_chat.send(
            request.user, values["revision"], values.get("text"), values.get("audio"),
        ))

    def delete(self, request):
        assistant_chat.clear(request.user)
        return Response(status=204)
