from django.urls import path

from .views import OrderCountsView, OrderListView

urlpatterns = [
    path("", OrderListView.as_view(), name="order-list"),
    path("/counts", OrderCountsView.as_view(), name="order-counts"),
]
