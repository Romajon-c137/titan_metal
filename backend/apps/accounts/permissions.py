"""Общие permission-классы для DRF."""

from __future__ import annotations

from rest_framework.permissions import BasePermission
from rest_framework.request import Request

from .enums import Role


class HasOrganization(BasePermission):
    """У пользователя должна быть организация; иначе 403 no_organization."""

    message = "no_organization"

    def has_permission(self, request: Request, view: object) -> bool:
        user = request.user
        return bool(user and user.is_authenticated and getattr(user, "organization_id", None))


class IsAdmin(BasePermission):
    message = "forbidden_role"

    def has_permission(self, request: Request, view: object) -> bool:
        user = request.user
        return bool(user and user.is_authenticated and getattr(user, "role", None) == Role.ADMIN)


class IsEmployee(BasePermission):
    message = "forbidden_role"

    def has_permission(self, request: Request, view: object) -> bool:
        user = request.user
        return bool(user and user.is_authenticated and getattr(user, "role", None) == Role.EMPLOYEE)
