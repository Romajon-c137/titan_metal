"""
Organization, User, Device, OtpChallenge.
Кастомная модель пользователя создаётся до первой миграции (ADR-0004).
"""

from __future__ import annotations

import uuid

from django.contrib.auth.models import AbstractBaseUser, BaseUserManager, PermissionsMixin
from django.db import models
from django.utils import timezone

from apps.core.models import TimestampedModel

from .enums import MasterGroup, OtpPurpose, Role


class Organization(models.Model):
    name = models.CharField(max_length=120)
    phone = models.CharField(max_length=20, blank=True, db_default="")
    email = models.EmailField(blank=True, db_default="")
    address = models.CharField(max_length=300, blank=True, db_default="")
    description = models.TextField(blank=True, db_default="")
    slug = models.SlugField(max_length=50, unique=True)
    timezone = models.CharField(max_length=64, default="Asia/Bishkek")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "accounts_organization"

    def __str__(self) -> str:  # pragma: no cover
        return self.name


class UserManager(BaseUserManager):
    """Менеджер пользователей: `phone` вместо `username`."""

    def create_user(
        self,
        phone: str,
        password: str | None = None,
        *,
        full_name: str = "",
        organization: Organization | None = None,
        role: str = Role.EMPLOYEE,
        **extra,
    ) -> "User":
        from apps.core.phones import normalize_phone

        e164 = normalize_phone(phone)
        user = self.model(
            phone=e164, full_name=full_name, organization=organization, role=role, **extra
        )
        if password:
            user.set_password(password)
        else:
            user.set_unusable_password()  # ADR-0013: активация через WhatsApp-код
        user.save(using=self._db)
        return user

    def create_superuser(self, phone: str, password: str, **extra) -> "User":
        extra.setdefault("is_staff", True)
        extra.setdefault("is_superuser", True)
        return self.create_user(phone, password=password, **extra)


class User(AbstractBaseUser, PermissionsMixin):
    """
    Пользователь CRM. `phone` — уникальный, в E.164.

    Активные сотрудники относятся к организации (`organization_id`). Суперпользователь
    Django admin — единственный случай `organization_id IS NULL` (см. constraint).
    """

    organization = models.ForeignKey(
        Organization, on_delete=models.PROTECT, related_name="users", null=True, blank=True
    )
    phone = models.CharField(max_length=20, unique=True)
    full_name = models.CharField(max_length=120, blank=True)
    role = models.CharField(max_length=16, choices=Role.choices, default=Role.EMPLOYEE)
    work_group = models.CharField(
        max_length=16, choices=MasterGroup.choices, default=MasterGroup.PRIMARY
    )
    position = models.CharField(max_length=120, blank=True, db_default="")
    note = models.TextField(blank=True, db_default="")
    age = models.PositiveSmallIntegerField(null=True, blank=True)
    experience_years = models.PositiveSmallIntegerField(null=True, blank=True)
    photo = models.TextField(blank=True, default="", db_default="")
    pbx_extension = models.CharField(max_length=8, blank=True, default="", db_default="")
    is_active = models.BooleanField(default=True)
    is_staff = models.BooleanField(default=False)
    phone_verified_at = models.DateTimeField(null=True, blank=True)
    token_version = models.PositiveIntegerField(default=0)
    last_seen_at = models.DateTimeField(null=True, blank=True)
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    USERNAME_FIELD = "phone"
    REQUIRED_FIELDS: list[str] = []

    objects = UserManager()

    class Meta:
        db_table = "accounts_user"
        constraints = [
            models.CheckConstraint(
                check=models.Q(organization__isnull=False) | models.Q(is_superuser=True),
                name="user_org_required_unless_superuser",
            ),
        ]

    def __str__(self) -> str:  # pragma: no cover
        return f"{self.full_name or self.phone}"

    @property
    def is_admin(self) -> bool:
        return self.role == Role.ADMIN

    def bump_token_version(self) -> None:
        """После смены пароля / деактивации / «выйти на всех устройствах»."""
        self.token_version += 1
        self.save(update_fields=["token_version"])


class Device(TimestampedModel):
    user = models.ForeignKey(User, on_delete=models.CASCADE, related_name="devices")
    device_id = models.UUIDField()
    platform = models.CharField(max_length=16)
    app_version = models.CharField(max_length=32, blank=True)
    push_token = models.TextField(blank=True)
    last_seen_at = models.DateTimeField(default=timezone.now)
    verified_at = models.DateTimeField(null=True, blank=True)
    revoked_at = models.DateTimeField(null=True, blank=True)

    class Meta:
        db_table = "accounts_device"
        constraints = [
            models.UniqueConstraint(
                fields=["user", "device_id"], name="device_user_deviceid_unique"
            ),
        ]

    @property
    def is_trusted(self) -> bool:
        return self.verified_at is not None and self.revoked_at is None


class OtpChallenge(models.Model):
    """Одноразовый код входа. `code_hash` — HMAC-SHA256."""

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    user = models.ForeignKey(User, on_delete=models.CASCADE, null=True, blank=True)
    phone = models.CharField(max_length=20)
    purpose = models.CharField(max_length=16, choices=OtpPurpose.choices)
    device_id = models.UUIDField()
    code_hash = models.CharField(max_length=64)
    attempts = models.SmallIntegerField(default=0)
    expires_at = models.DateTimeField()
    consumed_at = models.DateTimeField(null=True, blank=True)
    delivery_status = models.CharField(max_length=12, default="queued")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        db_table = "accounts_otp_challenge"
        indexes = [models.Index(fields=["phone", "created_at"], name="otp_phone_created_idx")]


class AdministrationAudit(models.Model):
    organization = models.ForeignKey(Organization, on_delete=models.PROTECT)
    actor = models.ForeignKey(User, on_delete=models.PROTECT)
    action = models.CharField(max_length=80)
    resource_id = models.PositiveBigIntegerField(null=True)
    data = models.JSONField(default=dict)
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-created_at", "-id"]
