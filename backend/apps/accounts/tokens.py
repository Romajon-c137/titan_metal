"""JWT с дополнительными claim'ами: role, org_id, device_id, token_version (05-auth §5.2)."""

from __future__ import annotations

from rest_framework_simplejwt.tokens import RefreshToken

from .models import User


class VersionedRefreshToken(RefreshToken):
    """Refresh с claim'ами версии токена и роли."""


def issue_tokens(user: User, device_id: str) -> dict:
    refresh = VersionedRefreshToken.for_user(user)
    refresh["org_id"] = user.organization_id
    refresh["role"] = user.role
    refresh["device_id"] = str(device_id)
    refresh["token_version"] = user.token_version
    access = refresh.access_token
    for key in ("org_id", "role", "device_id", "token_version"):
        access[key] = refresh[key]
    return {"access": str(access), "refresh": str(refresh), "access_expires_at": access["exp"]}
