"""HTTP views: заказы, назначение, действия, сотрудники для назначения."""

from __future__ import annotations

from rest_framework import serializers
from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.accounts.permissions import IsAdmin
from apps.core.errors import Forbidden, NotFound
from apps.core.idempotency import idempotent
from apps.core.pagination import CursorPage

from . import services
from .selectors import (
    employees_for_assign,
    filter_orders,
    get_visible_order,
    order_counts,
    visible_orders,
)
from .serializers import (
    ApproveBodySerializer,
    AssignBodySerializer,
    OrderCreateSerializer,
    OrderEditSerializer,
    OrderTransitionSerializer,
    ReasonBodySerializer,
    ReturnBodySerializer,
    UnassignBodySerializer,
    SubmitBodySerializer,
    serialize_order,
)


class OrderListView(APIView):
    def get(self, request: Request) -> Response:
        statuses = (
            request.query_params.get("status", "").split(",")
            if request.query_params.get("status")
            else None
        )
        district_id = request.query_params.get("district_id")
        assignee = request.query_params.get("assignee")
        query = request.query_params.get("query", "")
        qs = filter_orders(
            visible_orders(request.user),
            user=request.user,
            statuses=statuses,
            district_id=int(district_id) if district_id else None,
            assignee=assignee,
            query=query,
        )
        if "contact_id" in request.query_params:
            field = serializers.IntegerField(min_value=1)
            contact_id = field.run_validation(request.query_params["contact_id"])
            qs = qs.filter(contact_id=contact_id)
        paginator = CursorPage()
        page = paginator.paginate_queryset(qs, request)
        data = [serialize_order(request.user, o) for o in page]
        return paginator.get_paginated_response(data)

    @idempotent
    def post(self, request: Request) -> Response:
        if not request.user.is_admin:
            raise Forbidden(code="forbidden_role", title="Только admin")
        payload = OrderCreateSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        order = services.create_order(actor=request.user, **payload.validated_data)
        return Response(serialize_order(request.user, order), status=201)


class OrderDetailView(APIView):
    def get(self, request: Request, pk: int) -> Response:
        return Response(serialize_order(request.user, get_visible_order(request.user, pk)))

    @idempotent
    def patch(self, request: Request, pk: int) -> Response:
        payload = OrderEditSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        version = payload.validated_data.pop("version")
        order = services.edit_order(
            actor=request.user, order_id=pk, version=version, **payload.validated_data
        )
        return Response(serialize_order(request.user, order))


class OrderConversationView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        conversation_id = services.ensure_order_conversation(
            actor=request.user, order_id=pk
        )
        return Response({"conversation_id": conversation_id})


class OrderCountsView(APIView):
    def get(self, request: Request) -> Response:
        return Response(order_counts(request.user))


class OrderTransitionsView(APIView):
    def get(self, request: Request, pk: int) -> Response:
        order = get_visible_order(request.user, pk)
        # Employees can open only their own active order.
        if not request.user.is_admin and order.assignee_id != request.user.id:
            raise NotFound()
        return Response(
            {
                "results": OrderTransitionSerializer(
                    order.transitions.order_by("created_at"), many=True
                ).data
            }
        )


class _ActionMixin:
    action: str = ""

    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        if self.action in {"submit"}:
            payload = SubmitBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.submit_order(actor=request.user, order_id=pk, **payload.validated_data)
        elif self.action == "approve":
            payload = ApproveBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.approve_order(
                actor=request.user, order_id=pk, **payload.validated_data
            )
        elif self.action == "take":
            order = services.take_order(actor=request.user, order_id=pk)
        elif self.action == "assign":
            payload = AssignBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.assign_order(actor=request.user, order_id=pk, **payload.validated_data)
        elif self.action == "unassign":
            payload = UnassignBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.unassign_order(
                actor=request.user, order_id=pk, **payload.validated_data
            )
        elif self.action == "return":
            payload = ReturnBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.return_order(actor=request.user, order_id=pk, **payload.validated_data)
        elif self.action == "cancel":
            payload = ReasonBodySerializer(data=request.data)
            payload.is_valid(raise_exception=True)
            order = services.cancel_order(actor=request.user, order_id=pk, **payload.validated_data)
        else:  # pragma: no cover
            raise NotFound()
        return Response(serialize_order(request.user, order))


class TakeView(_ActionMixin, APIView):
    action = "take"


class AssignView(_ActionMixin, APIView):
    action = "assign"


class UnassignView(_ActionMixin, APIView):
    action = "unassign"


class SubmitView(_ActionMixin, APIView):
    action = "submit"


class ApproveView(_ActionMixin, APIView):
    action = "approve"


class ReturnView(_ActionMixin, APIView):
    action = "return"


class CancelView(_ActionMixin, APIView):
    action = "cancel"


class EmployeeListView(APIView):
    permission_classes = (*APIView.permission_classes, IsAdmin)

    def get(self, request: Request) -> Response:
        query = request.query_params.get("query", "")
        work_group = request.query_params.get("work_group")
        return Response(
            {"results": employees_for_assign(request.user, query=query, work_group=work_group)}
        )
