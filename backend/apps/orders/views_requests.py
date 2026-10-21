"""Views запросов (раздел «Запросы»)."""
from __future__ import annotations

from rest_framework.request import Request
from rest_framework.response import Response
from rest_framework.views import APIView

from apps.core.errors import NotFound
from apps.core.idempotency import idempotent
from apps.core.pagination import CursorPage

from . import request_services
from .request_selectors import filter_requests, pending_count, visible_requests
from .serializers import (
    OrderRequestApproveSerializer,
    OrderRequestCreateSerializer,
    serialize_request,
)


class OrderRequestListView(APIView):
    def get(self, request: Request) -> Response:
        statuses = request.query_params.get("status", "").split(",") if request.query_params.get("status") else None
        kinds = request.query_params.get("kind", "").split(",") if request.query_params.get("kind") else None
        order_id = request.query_params.get("order_id")
        qs = filter_requests(
            visible_requests(request.user),
            statuses=statuses,
            kinds=kinds,
            order_id=int(order_id) if order_id else None,
        )
        paginator = CursorPage()
        page = paginator.paginate_queryset(qs, request)
        data = [serialize_request(request.user, r) for r in page]
        return paginator.get_paginated_response(data)


class OrderRequestCountsView(APIView):
    def get(self, request: Request) -> Response:
        return Response({"pending": pending_count(request.user)})


class OrderRequestDetailView(APIView):
    def get(self, request: Request, pk: int) -> Response:
        req = visible_requests(request.user).filter(pk=pk).first()
        if req is None:
            raise NotFound()
        return Response(serialize_request(request.user, req))


class CreateRequestForOrderView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        payload = OrderRequestCreateSerializer(data=request.data)
        payload.is_valid(raise_exception=True)
        req = request_services.create_request(
            actor=request.user,
            order_id=pk,
            **payload.validated_data,
        )
        return Response(serialize_request(request.user, req), status=201)


class ApproveRequestView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        payload = OrderRequestApproveSerializer(data=request.data or {})
        payload.is_valid(raise_exception=True)
        req = request_services.approve_request(
            actor=request.user, request_id=pk, **payload.validated_data
        )
        return Response(serialize_request(request.user, req))


class RejectRequestView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        reason = (request.data or {}).get("reason", "")
        req = request_services.reject_request(actor=request.user, request_id=pk, reason=reason)
        return Response(serialize_request(request.user, req))


class WithdrawRequestView(APIView):
    @idempotent
    def post(self, request: Request, pk: int) -> Response:
        req = request_services.withdraw_request(actor=request.user, request_id=pk)
        return Response(serialize_request(request.user, req))
