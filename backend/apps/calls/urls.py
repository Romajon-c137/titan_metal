from django.urls import path

from .views import CallDetailView, CallListView, CallRecordingTicketView, CallRecordingView

urlpatterns = [
    path("", CallListView.as_view(), name="call-list"),
    path("<int:pk>", CallDetailView.as_view(), name="call-detail"),
    path("<int:pk>/recording", CallRecordingView.as_view(), name="call-recording"),
    path("<int:pk>/recording-ticket", CallRecordingTicketView.as_view(), name="call-recording-ticket"),
]
