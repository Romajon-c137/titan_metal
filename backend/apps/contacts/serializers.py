from rest_framework import serializers

from .models import Contact, ContactPhone
from .privacy import client_name


class ContactPhoneSerializer(serializers.ModelSerializer):
    has_whatsapp_chat = serializers.SerializerMethodField()

    class Meta:
        model = ContactPhone
        fields = ("e164", "is_primary", "has_whatsapp_chat")

    def get_has_whatsapp_chat(self, obj: ContactPhone) -> bool:
        return bool(obj.wa_chat_id)


class ContactSerializer(serializers.ModelSerializer):
    phones = ContactPhoneSerializer(many=True, read_only=True)
    conversation_id = serializers.SerializerMethodField()

    def get_conversation_id(self, obj: Contact) -> int | None:
        conversation = obj.conversations.filter(kind="private", is_archived=False).order_by("id").first()
        return conversation.id if conversation else None

    def to_representation(self, instance):
        data = super().to_representation(instance)
        request = self.context.get("request")
        if request and not request.user.is_admin:
            data["phones"] = []
            data["display_name"] = client_name(data["display_name"])
            data["note"] = ""
        return data

    class Meta:
        model = Contact
        fields = ("id", "display_name", "avatar_url", "note", "phones", "conversation_id", "created_at")


class ContactCreateSerializer(serializers.Serializer):
    display_name = serializers.CharField(max_length=120)
    phone = serializers.CharField(max_length=32)
    note = serializers.CharField(max_length=2000, allow_blank=True, required=False, default="")
    create_whatsapp_chat = serializers.BooleanField(required=False, default=False)


class WhatsAppCheckSerializer(serializers.Serializer):
    phone = serializers.CharField(max_length=32)


class ContactBriefSerializer(serializers.Serializer):
    id = serializers.IntegerField()
    display_name = serializers.CharField()
    primary_phone = serializers.CharField(allow_null=True)


class ContactUpdateSerializer(serializers.Serializer):
    display_name = serializers.CharField(max_length=120, required=False)
    note = serializers.CharField(max_length=2000, allow_blank=True, required=False)
    phone = serializers.CharField(max_length=32, required=False)

    def validate(self, attrs):
        if not attrs:
            raise serializers.ValidationError("Укажите хотя бы одно поле")
        return attrs
