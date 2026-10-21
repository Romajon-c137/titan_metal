"""Views: /auth/*, /me."""

from __future__ import annotations

from rest_framework import status
from rest_framework.permissions import AllowAny, IsAuthenticated
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from . import services
from .permissions import HasOrganization
from .serializers import (
    LoginRequestSerializer,
    MeSerializer,
    OtpRequestSerializer,
    OtpVerifySerializer,
    PasswordSetSerializer,
    RefreshRequestSerializer,
)


class LoginView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def post(self, request: Request) -> Response:
        payload = LoginRequestSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        result = services.login(**payload.validated_data)
        if "tokens" in result:
            return Response(
                {
                    **result["tokens"],
                    "user": MeSerializer(
                        _me_from_tokens(result["tokens"])
                    ).data,
                },
                status=200,
            )
        return Response(result["challenge"], status=202)


class OtpRequestView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def post(self, request: Request) -> Response:
        payload = OtpRequestSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        return Response(services.request_otp(**payload.validated_data), status=202)


class OtpVerifyView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def post(self, request: Request) -> Response:
        payload = OtpVerifySerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        result = services.verify_otp(**payload.validated_data)
        return Response(result, status=200)


class PasswordSetView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def post(self, request: Request) -> Response:
        payload = PasswordSetSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        return Response(
            services.set_password_from_token(
                token=payload.validated_data["password_setup_token"],
                password=payload.validated_data["password"],
            )["tokens"], status=200
        )


class RefreshView(APIView):
    permission_classes = (AllowAny,)
    authentication_classes = ()

    def post(self, request: Request) -> Response:
        from django.db import transaction
        from rest_framework_simplejwt.exceptions import TokenError
        from apps.core.errors import Unauthenticated
        from .models import User
        from .tokens import VersionedRefreshToken, issue_tokens

        payload = RefreshRequestSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        try:
            refresh = VersionedRefreshToken(payload.validated_data["refresh"])
        except TokenError as exc:
            raise Unauthenticated(code="token_invalid", title="Войдите заново") from exc
        with transaction.atomic():
            user = User.objects.select_for_update().filter(pk=refresh.get("user_id")).first()
            if (
                user is None
                or not user.is_active
                or refresh.get("token_version", 0) != user.token_version
                or not refresh.get("device_id")
            ):
                raise Unauthenticated(code="token_invalid", title="Войдите заново")
            # The first validation happened before waiting on the user lock.
            try:
                refresh.check_blacklist()
            except TokenError as exc:
                raise Unauthenticated(code="token_invalid", title="Войдите заново") from exc
            refresh.blacklist()
            return Response(issue_tokens(user, refresh["device_id"]), status=200)


class LogoutView(APIView):
    permission_classes = (IsAuthenticated,)

    def post(self, request: Request) -> Response:
        payload = RefreshRequestSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        services.logout(refresh_token=payload.validated_data["refresh"])
        return Response(status=204)


class MeView(APIView):
    permission_classes = (IsAuthenticated, HasOrganization)

    def get(self, request: Request) -> Response:
        services.touch_last_seen(request.user)
        return Response(MeSerializer(request.user).data)


def _me_from_tokens(tokens: dict) -> object:
    """Мини-хелпер для сериализации user после login; в продакшене мы храним user отдельно."""
    from rest_framework_simplejwt.tokens import UntypedToken

    from .models import User

    token = UntypedToken(tokens["access"])
    return User.objects.get(pk=token["user_id"])


def _user_by_claim(token) -> object:
    from .models import User

    return User.objects.get(pk=token["user_id"])
