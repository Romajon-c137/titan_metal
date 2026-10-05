from django.contrib import admin

from .models import Event


@admin.register(Event)
class EventAdmin(admin.ModelAdmin):
    list_display = ("organization", "seq", "type", "to_all", "to_admins", "created_at")
    list_filter = ("type", "to_all", "to_admins")
    readonly_fields = tuple(f.name for f in Event._meta.fields)
