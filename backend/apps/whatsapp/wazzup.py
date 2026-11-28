"""Small Wazzup User API v3 client. Secrets are sent only in headers."""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any

import httpx

from .config import WazzupCredentials

log = logging.getLogger(__name__)


class WazzupError(Exception):
    def __init__(self, message: str, *, retryable=False, ambiguous=False, status_code=None, body=None):
        super().__init__(message)
        self.retryable = retryable
        self.ambiguous = ambiguous
        self.status_code = status_code
        self.body = body


@dataclass
class WazzupClient:
    creds: WazzupCredentials
    timeout: httpx.Timeout = field(default_factory=lambda: httpx.Timeout(20.0, connect=5.0))

    def _request(self, method: str, path: str, payload: dict[str, Any] | None = None) -> Any:
        url = f"{self.creds.api_url.rstrip('/')}/{path.lstrip('/')}"
        try:
            with httpx.Client(timeout=self.timeout) as client:
                response = client.request(
                    method,
                    url,
                    headers={"Authorization": f"Bearer {self.creds.token}"},
                    **({"json": payload} if payload is not None else {}),
                )
        except httpx.ConnectError as exc:
            raise WazzupError(str(exc), retryable=True) from exc
        except (httpx.TimeoutException, httpx.WriteError) as exc:
            raise WazzupError(str(exc), ambiguous=method != "GET", retryable=method == "GET") from exc
        log.info("wazzup %s %s -> %s", method, path, response.status_code)
        try:
            data = response.json() if response.content else {}
        except ValueError:
            data = {"description": response.text[:200]}
        if response.status_code >= 500:
            raise WazzupError("Wazzup server error", ambiguous=method != "GET", status_code=response.status_code, body=data)
        if response.status_code >= 400:
            raise WazzupError("Wazzup request rejected", status_code=response.status_code, body=data)
        return data

    @staticmethod
    def _chat_id(chat_id: str) -> str:
        return chat_id.split("@", 1)[0] if chat_id.endswith("@c.us") else chat_id

    def send_message(self, *, chat_id: str, message: str, quoted_message_id: str | None = None, crm_message_id: str | None = None) -> str:
        payload = {
            "channelId": self.creds.channel_id,
            "chatType": "whatsapp" if chat_id.endswith("@c.us") else "whatsgroup",
            "chatId": self._chat_id(chat_id),
            "text": message,
        }
        if quoted_message_id:
            payload["refMessageId"] = quoted_message_id
        if crm_message_id:
            payload["crmMessageId"] = crm_message_id
        return str(self._request("POST", "message", payload).get("messageId") or "")

    def send_file_by_url(
        self,
        *,
        chat_id: str,
        content_uri: str,
        crm_message_id: str | None = None,
    ) -> str:
        payload = {
            "channelId": self.creds.channel_id,
            "chatType": "whatsapp" if chat_id.endswith("@c.us") else "whatsgroup",
            "chatId": self._chat_id(chat_id),
            "contentUri": content_uri,
        }
        if crm_message_id:
            payload["crmMessageId"] = crm_message_id
        return str(self._request("POST", "message", payload).get("messageId") or "")

    def edit_message(self, *, chat_id: str, message_id: str, text: str) -> dict[str, Any]:
        return self._request("PATCH", f"message/{message_id}", {"text": text})

    def delete_message(self, *, chat_id: str, message_id: str) -> dict[str, Any]:
        return self._request("DELETE", f"message/{message_id}")

    def get_state_instance(self) -> dict[str, Any]:
        channels = self._request("GET", "channels")
        channel = next((item for item in channels if item.get("channelId") == self.creds.channel_id), None)
        return {"stateInstance": (channel or {}).get("state", "unknown")}
