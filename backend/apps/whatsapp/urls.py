from django.urls import path

from .views import GreenApiWebhookView

urlpatterns = [
    path("green-api/<uuid:slug>/webhook", GreenApiWebhookView.as_view(), name="green-api-webhook"),
]
