"""Корневой URLconf. Пути /api/v1/ и служебные /healthz, /readyz, /admin/."""

from __future__ import annotations

from django.conf import settings
from django.contrib import admin
from django.urls import include, path
from drf_spectacular.views import SpectacularAPIView, SpectacularSwaggerView

from apps.conversations.views import ChatMediaView
from apps.core.views import healthz, media_without_chats, readyz
from apps.orders.views import OrderCountsView
from apps.orders.views_requests import OrderRequestCountsView
from apps.realtime.views import RealtimeTicketView
from apps.calls.views import (
    CallDetailView,
    CallListView,
    CallRecordingTicketView,
    CallRecordingView,
    InternalCdrImportView,
    InternalPbxRoutesView,
)

api_v1_patterns = [
    path("administration/", include("apps.accounts.urls_administration")),
    path("auth/", include("apps.accounts.urls_auth")),
    path("me", include("apps.accounts.urls_me")),
    path("districts", include("apps.districts.urls")),
    path("contacts", include("apps.contacts.urls_list")),
    path("contacts/", include("apps.contacts.urls_item")),
    path("employees", include("apps.orders.urls_employees")),
    path("orders/counts", OrderCountsView.as_view(), name="order-counts"),
    path("orders", include("apps.orders.urls_list")),
    path("orders/", include("apps.orders.urls_item")),
    path("order-requests/counts", OrderRequestCountsView.as_view(), name="request-counts"),
    path("order-requests", include("apps.orders.urls_requests_list")),
    path("order-requests/", include("apps.orders.urls_requests_item")),
    path("conversations", include("apps.conversations.urls_list")),
    path("conversations/", include("apps.conversations.urls_item")),
    path("integrations/", include("apps.whatsapp.urls")),
    path("calls", CallListView.as_view(), name="call-list"),
    path("realtime/ticket", RealtimeTicketView.as_view(), name="realtime-ticket"),
    path("calls/<int:pk>", CallDetailView.as_view(), name="call-detail"),
    path("calls/<int:pk>/recording", CallRecordingView.as_view(), name="call-recording"),
    path(
        "calls/<int:pk>/recording-ticket",
        CallRecordingTicketView.as_view(),
        name="call-recording-ticket",
    ),
]

urlpatterns = [
    path("media/chats/<int:pk>/<str:filename>", ChatMediaView.as_view()),
    path("healthz", healthz),
    path("readyz", readyz),
    path(settings.DJANGO_ADMIN_PATH, admin.site.urls),
    path("api/v1/", include((api_v1_patterns, "v1"))),
    path("internal/pbx/calls/import", InternalCdrImportView.as_view()),
    path("internal/pbx/routes", InternalPbxRoutesView.as_view()),
    path("api/schema/", SpectacularAPIView.as_view(), name="schema"),
    path("api/docs/", SpectacularSwaggerView.as_view(url_name="schema"), name="docs"),
    path("media/<path:path>", media_without_chats, {"document_root": settings.MEDIA_ROOT}),
]
