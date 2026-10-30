from django.urls import path

from .views import (
    ConversationDetailView,
    ConversationLocationView,
    ConversationCallTargetView,
    ConversationContactView,
    MessageActionView,
    MessagesView,
    ReadView,
)

urlpatterns = [
    path("<int:pk>", ConversationDetailView.as_view(), name="conversation-detail"),
    path("<int:pk>/call-target", ConversationCallTargetView.as_view(), name="conversation-call-target"),
    path("<int:pk>/location", ConversationLocationView.as_view(), name="conversation-location"),
    path("<int:pk>/contact", ConversationContactView.as_view(), name="conversation-contact"),
    path(
        "<int:pk>/messages/<int:message_id>/<str:action>",
        MessageActionView.as_view(),
        name="message-action",
    ),
    path("<int:pk>/messages", MessagesView.as_view(), name="conversation-messages"),
    path("<int:pk>/read", ReadView.as_view(), name="conversation-read"),
]
