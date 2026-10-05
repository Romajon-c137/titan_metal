from django.urls import path

from .views import ContactDetailView, WhatsAppCheckView

urlpatterns = [
    path("check-whatsapp", WhatsAppCheckView.as_view(), name="contact-check-whatsapp"),
    path("<int:pk>", ContactDetailView.as_view(), name="contact-detail"),
]
