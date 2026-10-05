from django.contrib import admin

from .models import District


@admin.register(District)
class DistrictAdmin(admin.ModelAdmin):
    list_display = ("name", "organization", "sort_order", "is_active")
    list_filter = ("is_active", "organization")
    search_fields = ("name",)
