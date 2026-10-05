from django.contrib import admin

from .models import Attachment, Conversation, Message


@admin.register(Conversation)
class ConversationAdmin(admin.ModelAdmin):
    list_display = ("title", "wa_chat_id", "organization", "unread_count", "last_message_at")
    search_fields = ("title", "wa_chat_id")
    list_filter = ("kind", "is_archived", "organization")


@admin.register(Message)
class MessageAdmin(admin.ModelAdmin):
    list_display = ("conversation", "direction", "type", "status", "provider_timestamp")
    list_filter = ("direction", "type", "status")


@admin.register(Attachment)
class AttachmentAdmin(admin.ModelAdmin):
    list_display = ("message", "kind", "mime_type", "size_bytes", "state")
