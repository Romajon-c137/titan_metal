from django.urls import path

from .views_requests import OrderRequestCountsView, OrderRequestListView

urlpatterns = [
    path("", OrderRequestListView.as_view(), name="request-list"),
    path("/counts", OrderRequestCountsView.as_view(), name="request-counts"),
]
