import base64

from django import forms
from django.utils.html import format_html
from rest_framework import serializers
from .administration import StaffInput

from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as BaseUserAdmin

from .models import Device, Organization, OtpChallenge, User


@admin.register(Organization)
class OrganizationAdmin(admin.ModelAdmin):
    list_display = ("name", "slug", "timezone", "created_at")
    search_fields = ("name", "slug")


class StaffProfileForm(forms.ModelForm):
    age = forms.IntegerField(label="Возраст (лет)", min_value=1, max_value=120, required=False)
    experience_years = forms.IntegerField(label="Стаж (лет)", min_value=0, max_value=100, required=False)
    photo_upload = forms.FileField(label="Фото", required=False,
                                 widget=forms.ClearableFileInput(attrs={"accept": "image/jpeg,image/png,image/webp"}))
    remove_photo = forms.BooleanField(label="Удалить фото", required=False)

    class Meta:
        model = User
        fields = "__all__"

    def clean_photo_upload(self):
        upload = self.cleaned_data.get("photo_upload")
        if upload is None:
            return None
        if upload.size > 512 * 1024:
            raise forms.ValidationError("Выберите фото до 512 КБ")
        raw = upload.read()
        mime = ("image/jpeg" if raw.startswith(b"\xff\xd8\xff") else
                "image/png" if raw.startswith(b"\x89PNG\r\n\x1a\n") else
                "image/webp" if raw.startswith(b"RIFF") and raw[8:12] == b"WEBP" else "")
        value = f"data:{mime};base64,{base64.b64encode(raw).decode('ascii')}"
        try:
            return StaffInput().validate_photo(value)
        except serializers.ValidationError as error:
            raise forms.ValidationError(error.detail) from error

    def save(self, commit=True):
        instance = super().save(commit=False)
        if self.cleaned_data.get("remove_photo"):
            instance.photo = ""
        elif self.cleaned_data.get("photo_upload"):
            instance.photo = self.cleaned_data["photo_upload"]
        if commit:
            instance.save()
            self.save_m2m()
        return instance


@admin.register(User)
class UserAdmin(BaseUserAdmin):
    form = StaffProfileForm
    add_form = StaffProfileForm
    ordering = ("phone",)
    list_display = ("phone", "full_name", "role", "work_group", "organization", "is_active", "is_staff")
    list_filter = ("role", "work_group", "is_active", "organization")
    search_fields = ("phone", "full_name")
    fieldsets = (
        (None, {"fields": ("phone", "password")}),
        (
            "Основное",
            {"fields": ("full_name", "role", "work_group", "organization", "phone_verified_at", "token_version")},
        ),
        (
            "Права",
            {"fields": ("is_active", "is_staff", "is_superuser", "groups", "user_permissions")},
        ),
        ("Профиль", {"fields": ("age", "experience_years", "photo_preview", "photo_upload", "remove_photo")}),
        ("Даты", {"fields": ("last_login", "last_seen_at")}),
    )
    add_fieldsets = (
        (None, {"classes": ("wide",), "fields": ("phone", "full_name", "role", "work_group", "organization", "age", "experience_years", "photo_upload")}),
    )
    readonly_fields = ("last_login", "last_seen_at", "phone_verified_at", "token_version", "photo_preview")

    @admin.display(description="Текущее фото")
    def photo_preview(self, obj):
        if not obj.photo:
            return "Фото не добавлено"
        return format_html('<img src="{}" alt="Фото сотрудника" style="width:96px;height:96px;object-fit:cover;border-radius:12px">', obj.photo)

    actions = ("bump_token_version", "deactivate")

    @admin.action(description="Выйти на всех устройствах")
    def bump_token_version(self, request, queryset):
        for u in queryset:
            u.bump_token_version()
            Device.objects.filter(user=u).update(verified_at=None)

    @admin.action(description="Деактивировать")
    def deactivate(self, request, queryset):
        queryset.update(is_active=False)


@admin.register(Device)
class DeviceAdmin(admin.ModelAdmin):
    list_display = ("user", "platform", "app_version", "verified_at", "revoked_at")
    readonly_fields = tuple(f.name for f in Device._meta.fields)


@admin.register(OtpChallenge)
class OtpChallengeAdmin(admin.ModelAdmin):
    list_display = ("phone", "purpose", "delivery_status", "attempts", "expires_at", "consumed_at")
    readonly_fields = tuple(f.name for f in OtpChallenge._meta.fields)
    list_filter = ("purpose", "delivery_status")
    search_fields = ("phone",)
