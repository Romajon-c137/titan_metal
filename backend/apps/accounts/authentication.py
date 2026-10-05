"""JWTAuthentication с проверкой token_version и активности пользователя."""

from __future__ import annotations

from rest_framework_simplejwt.authentication import JWTAuthentication
from rest_framework_simplejwt.exceptions import InvalidToken

from .models import User


class VersionedJWTAuthentication(JWTAuthentication):
    def get_user(self, validated_token) -> User:  # type: ignore[override]
        user = super().get_user(validated_token)
        claim_version = validated_token.get("token_version", 0)
        if user.token_version != claim_version:
            raise InvalidToken("token_invalid")
        return user
