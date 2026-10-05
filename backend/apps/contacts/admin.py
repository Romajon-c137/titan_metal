from django.contrib import admin

from .models import Contact, ContactPhone


class ContactPhoneInline(admin.TabularInline):
    model = ContactPhone
    extra = 0


@admin.register(Contact)
class ContactAdmin(admin.ModelAdmin):
    list_display = ("display_name", "organization", "created_at")
    list_filter = ("organization",)
    search_fields = ("display_name", "phones__e164")
    inlines = [ContactPhoneInline]
