import base64
import binascii
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError
from django.contrib.auth.password_validation import validate_password
from django.core.exceptions import ValidationError
from django.db import transaction, IntegrityError
from django.utils import timezone
from rest_framework import serializers
from rest_framework.response import Response
from rest_framework.views import APIView
from apps.accounts.permissions import IsAdmin
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.core.phones import normalize_phone
from apps.core.idempotency import idempotent
from apps.districts.models import District
from apps.orders.models import Order
from apps.orders.selectors import active_order_ids
from apps.whatsapp.models import WhatsAppInstance
from .enums import MasterGroup, Role
from .models import User, Organization, Device, AdministrationAudit


class AdminView(APIView):
    permission_classes = APIView.permission_classes + [IsAdmin]


def audit(actor, action, resource_id, data=None):
    AdministrationAudit.objects.create(
        organization_id=actor.organization_id,
        actor=actor,
        action=action,
        resource_id=resource_id,
        data={k: v for k, v in (data or {}).items() if k not in {"password", "photo"}},
    )


def company_data(org):
    return {
        key: getattr(org, key)
        for key in ("id", "name", "phone", "email", "address", "description", "timezone")
    }


def user_data(user):
    return {
        **{
            key: getattr(user, key)
            for key in ("id", "full_name", "phone", "role", "work_group", "is_active", "position", "note", "pbx_extension", "age", "experience_years", "photo")
        },
        "active_order_ids": active_order_ids(user),
        "created_at": user.created_at.isoformat(),
    }


class CompanyInput(serializers.Serializer):
    name = serializers.CharField(min_length=2, max_length=120)
    phone = serializers.CharField(max_length=32, allow_blank=True, required=False)
    email = serializers.EmailField(allow_blank=True, required=False)
    address = serializers.CharField(max_length=300, allow_blank=True, required=False)
    description = serializers.CharField(max_length=2000, allow_blank=True, required=False)
    timezone = serializers.CharField(max_length=64, required=False)

    def validate_phone(self, value):
        return normalize_phone(value) if value else ""

    def validate_timezone(self, value):
        try:
            ZoneInfo(value)
        except (ZoneInfoNotFoundError, ValueError):
            raise serializers.ValidationError("Неизвестный часовой пояс")
        return value


class StaffInput(serializers.Serializer):
    full_name = serializers.CharField(min_length=2, max_length=120)
    phone = serializers.CharField(max_length=32)
    role = serializers.ChoiceField(choices=["admin", "employee"], required=False)
    work_group = serializers.ChoiceField(choices=MasterGroup.choices, required=False)
    is_active = serializers.BooleanField(required=False)
    position = serializers.CharField(max_length=120, allow_blank=True, required=False)
    note = serializers.CharField(max_length=2000, allow_blank=True, required=False)
    age = serializers.IntegerField(min_value=1, max_value=120, allow_null=True, required=False)
    experience_years = serializers.IntegerField(min_value=0, max_value=100, allow_null=True, required=False)
    photo = serializers.CharField(max_length=700000, allow_blank=True, required=False)

    def validate_photo(self, value):
        if not value:
            return value
        try:
            header, encoded = value.split(",", 1)
            raw = base64.b64decode(encoded, validate=True)
        except (ValueError, binascii.Error):
            raise serializers.ValidationError("Некорректное фото")
        valid = (
            (header == "data:image/jpeg;base64" and raw.startswith(b"\xff\xd8\xff"))
            or (header == "data:image/png;base64" and raw.startswith(b"\x89PNG\r\n\x1a\n"))
            or (header == "data:image/webp;base64" and raw.startswith(b"RIFF") and raw[8:12] == b"WEBP")
        )
        if not valid or len(raw) > 512 * 1024:
            raise serializers.ValidationError("Выберите фото JPEG, PNG или WebP до 512 КБ")
        return value
    pbx_extension = serializers.RegexField(
        r"^(20[1-9]|210)$", allow_blank=True, required=False,
        error_messages={"invalid": "Внутренний номер должен быть от 201 до 210"},
    )
    password = serializers.CharField(min_length=8, max_length=128, write_only=True, required=False)

    def validate_phone(self, value):
        return normalize_phone(value)


class DistrictInput(serializers.Serializer):
    name = serializers.CharField(min_length=2, max_length=80)
    sort_order = serializers.IntegerField(min_value=0, required=False)
    is_active = serializers.BooleanField(required=False)


def district_data(d):
    return {key: getattr(d, key) for key in ("id", "name", "sort_order", "is_active")}


class OverviewView(AdminView):
    def get(self, request):
        org = request.user.organization
        from apps.contacts.models import Contact
        from apps.orders.models import OrderRequest

        return Response(
            {
                "company": company_data(org),
                "staff_count": org.users.count(),
                "active_staff_count": org.users.filter(is_active=True).count(),
                "district_count": District.objects.filter(organization=org, is_active=True).count(),
                "contact_count": Contact.objects.filter(organization=org).count(),
                "pending_requests": OrderRequest.objects.filter(
                    organization=org, status="pending"
                ).count(),
                "integrations": [
                    {"id": i.id, "name": i.id_instance, "state": i.state, "is_active": i.is_active}
                    for i in WhatsAppInstance.objects.filter(organization=org)
                ],
            }
        )


class CompanyView(AdminView):
    def get(self, request):
        return Response(company_data(request.user.organization))

    @idempotent
    @transaction.atomic
    def patch(self, request):
        payload = CompanyInput(data=request.data, partial=True)
        payload.is_valid(raise_exception=True)
        org = Organization.objects.select_for_update().get(pk=request.user.organization_id)
        for key, value in payload.validated_data.items():
            setattr(org, key, value)
        org.save()
        audit(request.user, "company.updated", org.id, payload.validated_data)
        return Response(company_data(org))


def save_staff(actor, data, pk=None):
    # Organization lock serializes administrator-count checks and user edits.
    Organization.objects.select_for_update().get(pk=actor.organization_id)
    if pk is None:
        if not data.get("password"):
            raise ValidationFailed(
                {"password": [{"code": "required", "message": "Задайте пароль для первого входа"}]}
            )
        user = User(organization_id=actor.organization_id, role="employee")
    else:
        user = (
            User.objects.select_for_update()
            .filter(pk=pk, organization_id=actor.organization_id)
            .first()
        )
        if user is None:
            raise NotFound()
        if user.id == actor.id and (
            data.get("is_active") is False or data.get("role", user.role) != "admin"
        ):
            raise Forbidden(title="Нельзя отключить себя или снять свою роль администратора")
        loses_admin = user.is_admin and (
            data.get("is_active", user.is_active) is False or data.get("role", user.role) != "admin"
        )
        if (
            loses_admin
            and not User.objects.filter(
                organization_id=actor.organization_id, role="admin", is_active=True
            )
            .exclude(pk=user.id)
            .exists()
        ):
            raise Conflict(code="last_admin", title="В компании должен остаться администратор")
        changes_assignment = (
            data.get("is_active") is False
            or data.get("role", user.role) != user.role
            or data.get("work_group", user.work_group) != user.work_group
        )
        if changes_assignment and Order.objects.filter(
            assignee=user, status__in=["in_progress", "review"]
        ).exists():
            raise Conflict(
                code="employee_busy", title="Сначала переназначьте или завершите заказы сотрудника"
            )
    effective_role = data.get("role", user.role)
    if effective_role == Role.EMPLOYEE and pk is None and "work_group" not in data:
        raise ValidationFailed(
            {"work_group": [{"code": "required", "message": "Выберите группу мастера"}]}
        )
    if User.objects.filter(phone=data.get("phone", user.phone)).exclude(pk=user.pk).exists():
        raise Conflict(code="phone_in_use", title="Этот номер уже используется")
    extension = data.get("pbx_extension", user.pbx_extension)
    if extension and User.objects.filter(
        organization_id=actor.organization_id, pbx_extension=extension
    ).exclude(pk=user.pk).exists():
        raise Conflict(code="extension_in_use", title="Этот внутренний номер уже назначен")
    if extension and extension != user.pbx_extension:
        active_contact_ids = Order.objects.filter(
            assignee=user, status="in_progress"
        ).values_list("contact_id", flat=True)
        route_conflict = (
            Order.objects.filter(
                organization_id=actor.organization_id,
                contact_id__in=active_contact_ids,
                status="in_progress",
                assignee__is_active=True,
            )
            .exclude(assignee=user)
            .exclude(assignee__pbx_extension="")
            .exclude(assignee__pbx_extension=extension)
            .exists()
        )
        if route_conflict:
            raise Conflict(
                code="contact_has_active_pbx_route",
                title="У активного клиента уже есть другой внутренний номер",
            )
    revoke = pk is not None and any(
        key in data and data[key] != getattr(user, key)
        for key in ("phone", "role", "work_group", "is_active")
    )
    password = data.get("password")
    for key, value in data.items():
        if key != "password":
            setattr(user, key, value)
    if password:
        try:
            validate_password(password, user=user)
        except ValidationError as exc:
            raise ValidationFailed(
                {"password": [{"code": "invalid", "message": " ".join(exc.messages)}]}
            ) from exc
        user.set_password(password)
        revoke = pk is not None
    if revoke:
        user.token_version += 1
    try:
        with transaction.atomic():
            user.save()
    except IntegrityError as exc:
        raise Conflict(code="phone_in_use", title="Этот номер уже используется") from exc
    if revoke:
        Device.objects.filter(user=user).update(revoked_at=timezone.now(), verified_at=None)
    audit(
        actor,
        "staff.created" if pk is None else "staff.updated",
        user.id,
        {**data, "password_changed": bool(password)},
    )
    return user


class TeamView(AdminView):
    def get(self, request):
        users = User.objects.filter(organization_id=request.user.organization_id).order_by(
            "-is_active", "full_name", "id"
        )
        return Response({"results": [user_data(user) for user in users]})

    @idempotent
    @transaction.atomic
    def post(self, request):
        payload = StaffInput(data=request.data)
        payload.is_valid(raise_exception=True)
        return Response(user_data(save_staff(request.user, payload.validated_data)), status=201)


class TeamDetailView(AdminView):
    def get(self, request, pk):
        user = User.objects.filter(pk=pk, organization_id=request.user.organization_id).first()
        if user is None:
            raise NotFound()
        return Response(user_data(user))

    @idempotent
    @transaction.atomic
    def patch(self, request, pk):
        payload = StaffInput(data=request.data, partial=True)
        payload.is_valid(raise_exception=True)
        return Response(user_data(save_staff(request.user, payload.validated_data, pk)))


class TeamRevokeView(AdminView):
    @idempotent
    @transaction.atomic
    def post(self, request, pk):
        user = (
            User.objects.select_for_update()
            .filter(pk=pk, organization_id=request.user.organization_id)
            .first()
        )
        if user is None:
            raise NotFound()
        user.bump_token_version()
        Device.objects.filter(user=user).update(revoked_at=timezone.now(), verified_at=None)
        audit(request.user, "staff.sessions_revoked", user.id)
        return Response({"ok": True})


class DistrictsView(AdminView):
    def get(self, request):
        return Response(
            {
                "results": [
                    district_data(d)
                    for d in District.objects.filter(
                        organization_id=request.user.organization_id
                    ).order_by("-is_active", "sort_order", "name")
                ]
            }
        )

    @idempotent
    @transaction.atomic
    def post(self, request):
        payload = DistrictInput(data=request.data)
        payload.is_valid(raise_exception=True)
        try:
            with transaction.atomic():
                d = District.objects.create(
                    organization_id=request.user.organization_id, **payload.validated_data
                )
        except IntegrityError as exc:
            raise Conflict(code="district_exists", title="Район с таким именем уже есть") from exc
        audit(request.user, "district.created", d.id, payload.validated_data)
        return Response(district_data(d), status=201)


class DistrictDetailView(AdminView):
    @idempotent
    @transaction.atomic
    def patch(self, request, pk):
        payload = DistrictInput(data=request.data, partial=True)
        payload.is_valid(raise_exception=True)
        d = (
            District.objects.select_for_update()
            .filter(pk=pk, organization_id=request.user.organization_id)
            .first()
        )
        if d is None:
            raise NotFound()
        for key, value in payload.validated_data.items():
            setattr(d, key, value)
        try:
            with transaction.atomic():
                d.save()
        except IntegrityError as exc:
            raise Conflict(code="district_exists", title="Район с таким именем уже есть") from exc
        audit(request.user, "district.updated", d.id, payload.validated_data)
        return Response(district_data(d))


class AuditView(AdminView):
    def get(self, request):
        return Response(
            {
                "results": [
                    {
                        "id": a.id,
                        "action": a.action,
                        "resource_id": a.resource_id,
                        "actor": a.actor.full_name or a.actor.phone,
                        "created_at": a.created_at.isoformat(),
                    }
                    for a in AdministrationAudit.objects.filter(
                        organization_id=request.user.organization_id
                    ).select_related("actor")[:100]
                ]
            }
        )
