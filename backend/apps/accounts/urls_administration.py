from django.urls import path
from .administration import (
    OverviewView,
    CompanyView,
    TeamView,
    TeamDetailView,
    TeamRevokeView,
    DistrictsView,
    DistrictDetailView,
    AuditView,
)

urlpatterns = [
    path("overview", OverviewView.as_view()),
    path("company", CompanyView.as_view()),
    path("team", TeamView.as_view()),
    path("team/<int:pk>", TeamDetailView.as_view()),
    path("team/<int:pk>/revoke", TeamRevokeView.as_view()),
    path("districts", DistrictsView.as_view()),
    path("districts/<int:pk>", DistrictDetailView.as_view()),
    path("audit", AuditView.as_view()),
]
