from django.urls import path

from .views_requests import (
    ApproveRequestView,
    OrderRequestDetailView,
    RejectRequestView,
    WithdrawRequestView,
)

urlpatterns = [
    path("<int:pk>", OrderRequestDetailView.as_view(), name="request-detail"),
    path("<int:pk>/approve", ApproveRequestView.as_view(), name="request-approve"),
    path("<int:pk>/reject", RejectRequestView.as_view(), name="request-reject"),
    path("<int:pk>/withdraw", WithdrawRequestView.as_view(), name="request-withdraw"),
]
