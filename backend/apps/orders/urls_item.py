from django.urls import path

from .attachments import OrderAttachmentDeleteView, OrderAttachmentsView
from .views import (
    ApproveView,
    AssignView,
    CancelView,
    OrderDetailView,
    OrderConversationView,
    OrderTransitionsView,
    ReturnView,
    SubmitView,
    TakeView,
    UnassignView,
)
from .views_requests import CreateRequestForOrderView

urlpatterns = [
    path("<int:pk>", OrderDetailView.as_view(), name="order-detail"),
    path("<int:pk>/take", TakeView.as_view(), name="order-take"),
    path("<int:pk>/assign", AssignView.as_view(), name="order-assign"),
    path("<int:pk>/unassign", UnassignView.as_view(), name="order-unassign"),
    path("<int:pk>/submit", SubmitView.as_view(), name="order-submit"),
    path("<int:pk>/approve", ApproveView.as_view(), name="order-approve"),
    path("<int:pk>/conversation", OrderConversationView.as_view(), name="order-conversation"),
    path("<int:pk>/return", ReturnView.as_view(), name="order-return"),
    path("<int:pk>/cancel", CancelView.as_view(), name="order-cancel"),
    path("<int:pk>/transitions", OrderTransitionsView.as_view(), name="order-transitions"),
    path("<int:pk>/requests", CreateRequestForOrderView.as_view(), name="order-request-create"),
    path("<int:pk>/attachments", OrderAttachmentsView.as_view(), name="order-attachments"),
    path("<int:pk>/attachments/<int:attachment_id>", OrderAttachmentDeleteView.as_view(), name="order-attachment-delete"),
]
