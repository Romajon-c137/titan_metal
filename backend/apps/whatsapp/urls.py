from django.urls import path

from .media import WazzupMediaView
from .views import GreenApiWebhookView, WazzupWebhookView

urlpatterns = [
    path("green-api/<uuid:slug>/webhook", GreenApiWebhookView.as_view(), name="green-api-webhook"),
    path("wazzup/<uuid:slug>/webhook", WazzupWebhookView.as_view(), name="wazzup-webhook"),
    path("wazzup/media/<int:message_id>/<str:filename>", WazzupMediaView.as_view(), name="wazzup-media"),
]
