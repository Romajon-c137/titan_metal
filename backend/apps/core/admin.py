from django.contrib import admin

from .models import IdempotencyRecord, OrganizationCounter


@admin.register(OrganizationCounter)
class OrganizationCounterAdmin(admin.ModelAdmin):
    list_display = ("organization", "key", "value")
    readonly_fields = ("value",)
    list_filter = ("key",)


@admin.register(IdempotencyRecord)
class IdempotencyRecordAdmin(admin.ModelAdmin):
    list_display = ("user", "method", "path", "state", "response_status", "created_at", "expires_at")
    readonly_fields = tuple(f.name for f in IdempotencyRecord._meta.fields)
    list_filter = ("state", "method")
    search_fields = ("path", "key")
