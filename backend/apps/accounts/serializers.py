"""Сериализаторы для accounts (auth, /me)."""

from __future__ import annotations

from rest_framework import serializers

from .enums import OtpPurpose
from .models import Organization, User


class DeviceInfoSerializer(serializers.Serializer):
    device_id = serializers.UUIDField()
    platform = serializers.ChoiceField(choices=["ios", "android", "web"])
    app_version = serializers.CharField(max_length=32, allow_blank=True, required=False, default="")


class LoginRequestSerializer(serializers.Serializer):
    phone = serializers.CharField(max_length=32)
    password = serializers.CharField(max_length=128, write_only=True)
    device = DeviceInfoSerializer()


class OtpRequestSerializer(serializers.Serializer):
    phone = serializers.CharField(max_length=32)
    purpose = serializers.ChoiceField(choices=OtpPurpose.choices)
    device = DeviceInfoSerializer()


class OtpVerifySerializer(serializers.Serializer):
    challenge_id = serializers.UUIDField()
    code = serializers.RegexField(r"^\d{6}$")


class PasswordSetSerializer(serializers.Serializer):
    password_setup_token = serializers.CharField()
    password = serializers.CharField(min_length=8, max_length=128, write_only=True)


class RefreshRequestSerializer(serializers.Serializer):
    refresh = serializers.CharField()


class OrganizationBriefSerializer(serializers.ModelSerializer):
    class Meta:
        model = Organization
        fields = ("id", "name", "timezone")


class MeSerializer(serializers.ModelSerializer):
    organization = OrganizationBriefSerializer()
    active_order_ids = serializers.SerializerMethodField()

    class Meta:
        model = User
        fields = (
            "id",
            "full_name",
            "phone",
            "role",
            "work_group",
            "photo",
            "organization",
            "active_order_ids",
        )

    def get_active_order_ids(self, obj: User) -> list[int]:
        from apps.orders.selectors import active_order_ids  # локальный импорт — избежать циклов

        return active_order_ids(obj)
