"""Сервисы и view для загрузки фото к заказу."""

from __future__ import annotations

from django.conf import settings
from django.db import transaction
from rest_framework import serializers
from rest_framework.parsers import MultiPartParser
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.core.errors import Forbidden, NotFound, ValidationFailed

from . import policy
from .enums import OrderAccess, OrderStatus
from .models import Order
from .models_attachments import OrderAttachment
from .selectors import get_visible_order

MAX_PHOTO_MB = 15


class AttachmentSerializer(serializers.ModelSerializer):
    url = serializers.SerializerMethodField()
    thumbnail_url = serializers.SerializerMethodField()
    created_by_name = serializers.SerializerMethodField()

    class Meta:
        model = OrderAttachment
        fields = (
            "id",
            "kind",
            "url",
            "thumbnail_url",
            "file_name",
            "size_bytes",
            "created_at",
            "created_by_name",
        )

    def get_url(self, obj: OrderAttachment) -> str:
        base = getattr(settings, "PUBLIC_BASE_URL", "").rstrip("/")
        return f"{base}{obj.file.url}"

    def get_thumbnail_url(self, obj: OrderAttachment) -> str | None:
        if not obj.thumbnail:
            return None
        base = getattr(settings, "PUBLIC_BASE_URL", "").rstrip("/")
        return f"{base}{obj.thumbnail}"

    def get_created_by_name(self, obj: OrderAttachment) -> str:
        return obj.created_by.full_name if obj.created_by_id else ""


class OrderAttachmentsView(APIView):
    parser_classes = (MultiPartParser,)

    def get(self, request: Request, pk: int) -> Response:
        order = get_visible_order(request.user, pk)
        if policy.access_level(request.user, order) != OrderAccess.FULL:
            raise Forbidden(code="forbidden", title="Фотографии доступны после принятия заказа")
        qs = order.attachments.select_related("created_by").order_by("-created_at")
        kind = request.query_params.get("kind")
        if kind:
            qs = qs.filter(kind=kind)
        return Response({"results": AttachmentSerializer(qs, many=True).data})

    def post(self, request: Request, pk: int) -> Response:
        order = get_visible_order(request.user, pk)
        # policy: и админ, и исполнитель могут прикреплять
        if not request.user.is_admin and (
            order.assignee_id != request.user.id or order.status != OrderStatus.IN_PROGRESS
        ):
            raise Forbidden(code="forbidden", title="Только исполнитель или админ")
        file = request.FILES.get("file")
        kind = request.data.get("kind") or OrderAttachment.PHOTO
        if not file:
            raise ValidationFailed({"file": [{"code": "required", "message": "Файл обязателен"}]})
        if file.size > MAX_PHOTO_MB * 1024 * 1024:
            raise ValidationFailed(
                {"file": [{"code": "too_large", "message": f"Не больше {MAX_PHOTO_MB} MB"}]}
            )
        if kind not in {OrderAttachment.PHOTO, OrderAttachment.REPORT}:
            raise ValidationFailed(
                {"kind": [{"code": "invalid", "message": "Только photo или report"}]}
            )

        with transaction.atomic():
            att = OrderAttachment.objects.create(
                organization_id=order.organization_id,
                order=order,
                kind=kind,
                file=file,
                mime_type=getattr(file, "content_type", "") or "",
                size_bytes=file.size,
                file_name=file.name[:255],
                created_by=request.user,
            )
        return Response(AttachmentSerializer(att).data, status=201)


class OrderAttachmentDeleteView(APIView):
    def delete(self, request: Request, pk: int, attachment_id: int) -> Response:
        order = get_visible_order(request.user, pk)
        att = order.attachments.filter(pk=attachment_id).first()
        if att is None:
            raise NotFound()
        if not request.user.is_admin and att.created_by_id != request.user.id:
            raise Forbidden(code="forbidden", title="Только автор или админ")
        att.file.delete(save=False)
        att.delete()
        return Response(status=204)
