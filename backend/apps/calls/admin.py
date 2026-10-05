from django.contrib import admin

from .models import Call


@admin.register(Call)
class CallAdmin(admin.ModelAdmin):
    list_display = (
        "started_at",
        "direction",
        "status",
        "client_phone",
        "employee_extension",
        "billsec",
    )
    list_filter = ("direction", "status", "organization")
    search_fields = ("client_phone", "source", "destination", "pbx_linkedid")
    readonly_fields = ("pbx_linkedid", "synced_at", "created_at")
