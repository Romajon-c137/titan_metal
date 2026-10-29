from django.conf import settings
from rest_framework.generics import get_object_or_404
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.permissions import IsAdmin
from apps.core.errors import NotFound
from apps.core.idempotency import idempotent
from apps.core.phones import normalize_phone
from apps.whatsapp.client import GreenApiClient, GreenApiError
from apps.whatsapp.config import get_credentials
from apps.whatsapp.models import WhatsAppInstance

from . import services
from .selectors import search_contacts, visible_contacts
from .serializers import (
    ContactCreateSerializer,
    ContactSerializer,
    ContactUpdateSerializer,
    WhatsAppCheckSerializer,
)


class ContactListView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def get(self, request: Request) -> Response:
        query = request.query_params.get("query", "")
        qs = search_contacts(request.user, query)
        return Response(
            {
                "results": ContactSerializer(qs, many=True).data,
                "next_cursor": None,
                "has_more": False,
            }
        )
    @idempotent
    def post(self, request: Request) -> Response:
        payload = ContactCreateSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        contact = services.create_contact(actor=request.user, **payload.validated_data)
        return Response(ContactSerializer(contact, context={"request": request}).data, status=201)


class ContactDetailView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def get(self, request: Request, pk: int) -> Response:
        contact = visible_contacts(request.user).filter(pk=pk).first()
        if contact is None:
            raise NotFound()
        return Response(ContactSerializer(contact, context={"request": request}).data)

    @idempotent
    def patch(self, request: Request, pk: int) -> Response:
        payload = ContactUpdateSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        contact = services.update_contact(
            actor=request.user, contact_id=pk, **payload.validated_data
        )
        return Response(ContactSerializer(contact, context={"request": request}).data)


class WhatsAppCheckView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]

    def post(self, request: Request) -> Response:
        payload = WhatsAppCheckSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        phone = normalize_phone(payload.validated_data["phone"])
        instance = (
            WhatsAppInstance.objects.filter(
                organization_id=request.user.organization_id, is_active=True
            )
            .order_by("id")
            .first()
        )
        if instance is None:
            return Response(
                {"phone": phone, "status": "unknown", "exists_whatsapp": None}
            )
        # Wazzup has no non-destructive number lookup. Keep messaging on
        # Wazzup, but use the separately configured Green API service account
        # exclusively for checkWhatsapp.
        check_instance_id = (
            instance.id_instance
            if instance.provider == WhatsAppInstance.GREEN_API
            else settings.GREEN_API_OTP_INSTANCE
        )
        creds = get_credentials(check_instance_id)
        if creds is None:
            return Response(
                {"phone": phone, "status": "unknown", "exists_whatsapp": None}
            )
        try:
            exists = GreenApiClient(creds=creds).check_whatsapp(phone=phone)
        except GreenApiError:
            return Response(
                {"phone": phone, "status": "unknown", "exists_whatsapp": None}
            )
        return Response(
            {
                "phone": phone,
                "status": "available" if exists else "unavailable",
                "exists_whatsapp": exists,
            }
        )
