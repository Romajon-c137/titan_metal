from django.contrib import admin

from .models import InboundWebhook, WhatsAppInstance


@admin.register(WhatsAppInstance)
class WhatsAppInstanceAdmin(admin.ModelAdmin):
    list_display = ("id_instance", "provider", "wazzup_channel_id", "organization", "state", "is_active", "webhook_slug")
    list_filter = ("provider", "is_active", "organization")


@admin.register(InboundWebhook)
class InboundWebhookAdmin(admin.ModelAdmin):
    list_display = ("id", "instance", "type_webhook", "status", "attempts", "received_at", "processed_at")
    list_filter = ("status", "type_webhook")
    readonly_fields = tuple(f.name for f in InboundWebhook._meta.fields)
