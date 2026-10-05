"""Курсорная пагинация с полями results / next_cursor / has_more (04-api-conventions §4.4)."""
from __future__ import annotations

from typing import Any

from rest_framework.pagination import CursorPagination
from rest_framework.response import Response


class CursorPage(CursorPagination):
    ordering = ("-created_at", "-id")
    page_size = 20
    max_page_size = 100
    page_size_query_param = "limit"
    cursor_query_param = "cursor"

    def get_paginated_response(self, data: list[Any]) -> Response:
        next_url = self.get_next_link()
        return Response(
            {
                "results": data,
                "next_cursor": self._extract_cursor(next_url),
                "has_more": next_url is not None,
            }
        )

    def _extract_cursor(self, url: str | None) -> str | None:
        if url is None:
            return None
        from urllib.parse import parse_qs, urlsplit

        return parse_qs(urlsplit(url).query).get(self.cursor_query_param, [None])[0]
