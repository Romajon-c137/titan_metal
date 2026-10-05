from django.urls import path

from .views import (
    LoginView,
    LogoutView,
    OtpRequestView,
    OtpVerifyView,
    PasswordSetView,
    RefreshView,
)

urlpatterns = [
    path("login", LoginView.as_view(), name="auth-login"),
    path("refresh", RefreshView.as_view(), name="auth-refresh"),
    path("logout", LogoutView.as_view(), name="auth-logout"),
    path("otp/request", OtpRequestView.as_view(), name="auth-otp-request"),
    path("otp/verify", OtpVerifyView.as_view(), name="auth-otp-verify"),
    path("password/set", PasswordSetView.as_view(), name="auth-password-set"),
]
