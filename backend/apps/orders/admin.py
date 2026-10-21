from django.contrib import admin

from .models import Order, OrderRequest, OrderTransition


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_display = ("number", "title", "work_group", "status", "assignee", "district", "is_extra", "employee_amount", "created_at")
    list_filter = ("status", "is_extra", "district", "organization")
    search_fields = ("number", "title", "address")
    autocomplete_fields = ("assignee", "created_by", "contact", "district")


@admin.register(OrderTransition)
class OrderTransitionAdmin(admin.ModelAdmin):
    list_display = ("order", "action", "from_status", "to_status", "actor", "created_at")
    readonly_fields = tuple(f.name for f in OrderTransition._meta.fields)
    list_filter = ("action",)


@admin.register(OrderRequest)
class OrderRequestAdmin(admin.ModelAdmin):
    list_display = ("order", "kind", "status", "author", "created_at", "resolved_at")
    list_filter = ("kind", "status")
    search_fields = ("order__number",)
