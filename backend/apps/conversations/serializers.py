from __future__ import annotations

from datetime import timedelta
from urllib.parse import quote

from django.conf import settings
from django.core import signing
from django.utils import timezone
from rest_framework import serializers

from apps.contacts.privacy import client_name, hide_client_phone

from .models import Conversation, Message
from .selectors import conversation_title


class ConversationSerializer(serializers.ModelSerializer):
    title = serializers.SerializerMethodField()
    latest_order_status = serializers.CharField(read_only=True, allow_null=True, default=None)
    connection_state = serializers.CharField(source="instance.state", read_only=True)

    def get_title(self, obj: Conversation) -> str:
        return conversation_title(obj)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        request = self.context.get("request")
        if request and not request.user.is_admin:
            data["title"] = client_name(data["title"])
            data["wa_chat_id"] = ""
            data["last_message_preview"] = hide_client_phone(data["last_message_preview"], instance.wa_chat_id)
        return data

    class Meta:
        model = Conversation
        fields = (
            "id",
            "title",
            "avatar_url",
            "wa_chat_id",
            "last_message_at",
            "last_message_preview",
            "unread_count",
            "is_archived",
            "contact_id",
            "kind",
            "connection_state",
            "latest_order_status",
        )


class MessageSerializer(serializers.ModelSerializer):
    call_status = serializers.SerializerMethodField()
    can_retry = serializers.SerializerMethodField()
    send_error = serializers.SerializerMethodField()
    send_error_code = serializers.SerializerMethodField()
    quoted_text = serializers.SerializerMethodField()
    action_state = serializers.SerializerMethodField()
    can_edit = serializers.SerializerMethodField()
    can_delete = serializers.SerializerMethodField()
    poll_options = serializers.SerializerMethodField()
    sender_full_name = serializers.SerializerMethodField()
    media_url = serializers.SerializerMethodField()
    thumbnail_url = serializers.SerializerMethodField()
    file_name = serializers.SerializerMethodField()
    size_bytes = serializers.SerializerMethodField()
    duration_ms = serializers.SerializerMethodField()
    latitude = serializers.SerializerMethodField()
    longitude = serializers.SerializerMethodField()
    location_name = serializers.SerializerMethodField()
    location_address = serializers.SerializerMethodField()

    class Meta:
        model = Message
        fields = (
            "id",
            "direction",
            "call_status",
            "type",
            "text",
            "status",
            "provider_timestamp",
            "created_at",
            "edited_at",
            "deleted_at",
            "sender_full_name",
            "client_message_id",
            "media_url",
            "thumbnail_url",
            "file_name",
            "size_bytes",
            "duration_ms",
            "latitude",
            "longitude",
            "location_name",
            "location_address",
            "quoted_text",
            "action_state",
            "can_edit",
            "can_delete",
            "poll_options",
            "can_retry",
            "send_error",
            "send_error_code",
        )

    def get_call_status(self, obj: Message) -> str | None:
        return (obj.payload or {}).get("call_status") if obj.type == "call" else None

    def _own(self, obj: Message) -> bool:
        request = self.context.get("request")
        return bool(
            request
            and obj.sender_user_id == request.user.id
            and obj.direction == "out"
            and obj.provider_message_id
            and not obj.deleted_at
        )

    def get_can_retry(self, obj: Message) -> bool:
        request = self.context.get("request")
        return bool(
            request
            and obj.sender_user_id == request.user.id
            and obj.direction == "out"
            and obj.status == "failed"
            and not obj.deleted_at
        )

    def get_send_error(self, obj: Message) -> str | None:
        return {
            "not_authorized": "Подключите WhatsApp заново",
            "send_failed": "Не удалось отправить. Можно повторить",
            "outcome_unknown": "Результат отправки неизвестен. Не отправляйте повторно",
        }.get((obj.payload or {}).get("send_error"))

    def get_send_error_code(self, obj: Message) -> str | None:
        return (obj.payload or {}).get("send_error_code")

    def get_can_edit(self, obj: Message) -> bool:
        return (
            self._own(obj)
            and obj.type == "text"
            and timezone.now() - (obj.provider_timestamp or obj.created_at) <= timedelta(minutes=15)
        )

    def get_can_delete(self, obj: Message) -> bool:
        return self._own(obj) and timezone.now() - (
            obj.provider_timestamp or obj.created_at
        ) <= timedelta(hours=60)

    def to_representation(self, instance):
        data = super().to_representation(instance)
        request = self.context.get("request")
        if request and not request.user.is_admin:
            for key in ("text", "quoted_text", "sender_full_name", "file_name", "location_name", "location_address"):
                data[key] = hide_client_phone(data.get(key), instance.conversation.wa_chat_id)
        if instance.deleted_at:
            for key in (
                "text",
                "media_url",
                "thumbnail_url",
                "file_name",
                "latitude",
                "longitude",
                "location_name",
                "quoted_text",
            ):
                data[key] = "" if key == "text" else None
        return data

    def get_quoted_text(self, obj: Message) -> str | None:
        if obj.quoted_id:
            return (
                "Сообщение удалено"
                if obj.quoted.deleted_at
                else obj.quoted.text or f"[{obj.quoted.type}]"
            )
        return None

    def get_action_state(self, obj: Message) -> dict | None:
        action = (obj.payload or {}).get("message_action")
        return {key: action.get(key) for key in ("id", "kind", "state")} if action else None

    def get_poll_options(self, obj: Message) -> list[str]:
        if obj.deleted_at:
            return []
        payload = obj.payload or {}
        return payload.get("poll_options") or [
            item.get("optionName", "")
            for item in payload.get("pollMessageData", {}).get("options", [])
        ]

    def get_sender_full_name(self, obj: Message) -> str | None:
        return obj.sender_user.full_name if obj.sender_user_id else None

    def _payload(self, obj: Message) -> dict:
        return obj.payload or {}

    def get_media_url(self, obj: Message) -> str | None:
        p = self._payload(obj)
        url = (
            p.get("download_url")
            or p.get("fileMessageData", {}).get("downloadUrl")
            or p.get("imageMessageData", {}).get("downloadUrl")
        )
        if url:
            return url
        # локально загруженное вложение
        local = p.get("local_media_url")
        if local:
            request = self.context.get("request")
            if request is None:
                return None
            token = signing.dumps(
                {
                    "conversation_id": obj.conversation_id,
                    "filename": local.rsplit("/", 1)[-1],
                    "user_id": request.user.id,
                },
                salt="chat-media",
            )
            base = getattr(settings, "PUBLIC_BASE_URL", "").rstrip("/")
            return f"{base}{local}?token={quote(token)}"
        return None

    def get_thumbnail_url(self, obj: Message) -> str | None:
        p = self._payload(obj)
        return p.get("thumbnail_url")

    def get_file_name(self, obj: Message) -> str | None:
        p = self._payload(obj)
        return p.get("file_name") or p.get("fileMessageData", {}).get("fileName")

    def get_size_bytes(self, obj: Message) -> int | None:
        p = self._payload(obj)
        v = p.get("size_bytes")
        return int(v) if v else None

    def get_duration_ms(self, obj: Message) -> int | None:
        p = self._payload(obj)
        duration_ms = p.get("duration_ms")
        if duration_ms is not None:
            return int(duration_ms)
        seconds = p.get("audioMessageData", {}).get("seconds")
        return int(seconds) * 1000 if seconds is not None else None

    def get_latitude(self, obj: Message) -> float | None:
        p = self._payload(obj)
        v = p.get("latitude", p.get("locationMessageData", {}).get("latitude"))
        return float(v) if v is not None else None

    def get_longitude(self, obj: Message) -> float | None:
        p = self._payload(obj)
        v = p.get("longitude", p.get("locationMessageData", {}).get("longitude"))
        return float(v) if v is not None else None

    def get_location_name(self, obj: Message) -> str | None:
        p = self._payload(obj)
        return p.get("location_name") or p.get("locationMessageData", {}).get("nameLocation")

    def get_location_address(self, obj: Message) -> str | None:
        p = self._payload(obj)
        return p.get("location_address") or p.get("locationMessageData", {}).get("address")


class SendMessageSerializer(serializers.Serializer):
    contact_id = serializers.IntegerField(required=False, min_value=1)
    forward_message_id = serializers.IntegerField(required=False, min_value=1)
    poll_question = serializers.CharField(required=False, max_length=255)
    poll_options = serializers.ListField(
        child=serializers.CharField(max_length=100), min_length=2, max_length=12, required=False
    )
    multiple_answers = serializers.BooleanField(required=False, default=False)
    text = serializers.CharField(required=False, allow_blank=True, max_length=4096)
    client_message_id = serializers.UUIDField(required=False)
    quoted_message_id = serializers.IntegerField(required=False, min_value=1)
    # Медиа: либо file (multipart), либо location
    latitude = serializers.FloatField(required=False, min_value=-90, max_value=90)
    longitude = serializers.FloatField(required=False, min_value=-180, max_value=180)
    location_name = serializers.CharField(required=False, allow_blank=True, max_length=200)
