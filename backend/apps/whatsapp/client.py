"""
GreenApiClient — минимальный клиент.
Токен в URL — маскируется в логах.
"""

from __future__ import annotations

import logging
from dataclasses import dataclass, field
from typing import Any

import httpx

from .config import InstanceCredentials

log = logging.getLogger(__name__)
# httpx logs full request URLs, which include the Green API token.
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)


class GreenApiError(Exception):
    def __init__(
        self,
        message: str,
        *,
        retryable: bool = False,
        ambiguous: bool = False,
        status_code: int | None = None,
        body: Any = None,
    ) -> None:
        super().__init__(message)
        self.retryable = retryable
        self.ambiguous = ambiguous
        self.status_code = status_code
        self.body = body


@dataclass
class GreenApiClient:
    creds: InstanceCredentials
    timeout: httpx.Timeout = field(default_factory=lambda: httpx.Timeout(20.0, connect=5.0))

    def _url(self, method: str) -> str:
        base = self.creds.api_url.rstrip("/")
        return f"{base}/waInstance{self.creds.id_instance}/{method}/{self.creds.token}"

    def _post(self, method: str, payload: dict[str, Any]) -> dict[str, Any]:
        return self._request(method, payload)

    def _request(
        self, method: str, payload: dict[str, Any] | None = None, *, http_method: str = "POST"
    ) -> Any:
        url = self._url(method)
        safe_url = self._mask(url)
        try:
            with httpx.Client(timeout=self.timeout) as client:
                resp = client.request(
                    http_method, url, **({"json": payload} if payload is not None else {})
                )
        except httpx.ConnectError as exc:
            raise GreenApiError(str(exc), retryable=True) from exc
        except (httpx.TimeoutException, httpx.WriteError) as exc:
            raise GreenApiError(str(exc), ambiguous=True) from exc

        log.info("green_api %s -> %s", safe_url, resp.status_code)
        if resp.status_code >= 500:
            raise GreenApiError(
                f"5xx: {resp.text[:200]}",
                ambiguous=True,
                status_code=resp.status_code,
                body=resp.text,
            )
        try:
            data = resp.json() if resp.content else {}
        except ValueError as exc:
            raise GreenApiError(
                "non-json response", status_code=resp.status_code, body=resp.text
            ) from exc
        if resp.status_code >= 400:
            raise GreenApiError(
                f"{resp.status_code}: {data}", status_code=resp.status_code, body=data
            )
        return data

    def _mask(self, url: str) -> str:
        return url.replace(self.creds.token, "***")

    # ---- API-методы --------------------------------------------------

    def send_message(
        self, *, chat_id: str, message: str, quoted_message_id: str | None = None
    ) -> str:
        payload: dict[str, Any] = {"chatId": chat_id, "message": message}
        if quoted_message_id:
            payload["quotedMessageId"] = quoted_message_id
        data = self._post("sendMessage", payload)
        return str(data.get("idMessage") or "")

    def check_whatsapp(self, *, phone: str) -> bool:
        """Return whether *phone* is registered in WhatsApp.

        Green API accepts either a phone number or a ``@c.us`` chat id.  We
        deliberately request a fresh result because this check is performed
        while an administrator is creating a customer.
        """
        digits = "".join(character for character in phone if character.isdigit())
        data = self._post(
            "checkWhatsapp", {"chatId": f"{digits}@c.us", "force": True}
        )
        return data.get("existsWhatsapp") is True

    def send_location(
        self, *, chat_id: str, latitude: float, longitude: float, name: str = ""
    ) -> str:
        payload = {
            "chatId": chat_id,
            "latitude": latitude,
            "longitude": longitude,
            "nameLocation": name,
        }
        data = self._post("sendLocation", payload)
        return str(data.get("idMessage") or "")

    def send_file_by_upload(
        self, *, chat_id: str, file_path: str, file_name: str = "", caption: str = ""
    ) -> str:
        """multipart upload to Green API sendFileByUpload."""
        base = self.creds.media_url or self.creds.api_url
        url = f"{base.rstrip('/')}/waInstance{self.creds.id_instance}/sendFileByUpload/{self.creds.token}"
        data = {"chatId": chat_id}
        if caption:
            data["caption"] = caption
        if file_name:
            data["fileName"] = file_name
        try:
            with open(file_path, "rb") as f:
                with httpx.Client(timeout=httpx.Timeout(60.0, connect=5.0)) as client:
                    resp = client.post(url, data=data, files={"file": (file_name or "file", f)})
        except httpx.ConnectError as exc:
            raise GreenApiError(str(exc), retryable=True) from exc
        except (httpx.TimeoutException, httpx.WriteError) as exc:
            raise GreenApiError(str(exc), ambiguous=True) from exc
        if resp.status_code >= 500:
            raise GreenApiError(
                f"5xx: {resp.text[:200]}", ambiguous=True, status_code=resp.status_code
            )
        try:
            payload = resp.json()
        except ValueError as exc:
            raise GreenApiError("non-json", status_code=resp.status_code, body=resp.text) from exc
        if resp.status_code >= 400:
            raise GreenApiError(
                f"{resp.status_code}: {payload}", status_code=resp.status_code, body=payload
            )
        return str(payload.get("idMessage") or "")

    def set_settings(self, settings: dict[str, Any]) -> dict[str, Any]:
        return self._post("setSettings", settings)

    def edit_message(self, *, chat_id: str, message_id: str, text: str) -> dict[str, Any]:
        return self._post(
            "editMessage", {"chatId": chat_id, "idMessage": message_id, "message": text}
        )

    def send_contact(self, *, chat_id: str, contact: dict) -> str:
        return str(
            self._post("sendContact", {"chatId": chat_id, "contact": contact}).get("idMessage")
            or ""
        )

    def send_poll(self, *, chat_id: str, question: str, options: list[str], multiple: bool) -> str:
        data = self._post(
            "sendPoll",
            {
                "chatId": chat_id,
                "message": question,
                "options": [{"optionName": option} for option in options],
                "multipleAnswers": multiple,
            },
        )
        return str(data.get("idMessage") or "")

    def forward_message(self, *, chat_id: str, source_chat: str, message_id: str) -> str:
        data = self._post(
            "forwardMessages",
            {"chatId": chat_id, "chatIdFrom": source_chat, "messages": [message_id]},
        )
        ids = data.get("messages", [])
        return str(ids[0]) if ids else ""

    def delete_message(self, *, chat_id: str, message_id: str) -> dict[str, Any]:
        return self._post("deleteMessage", {"chatId": chat_id, "idMessage": message_id})

    def get_state_instance(self) -> dict[str, Any]:
        return self._request("getStateInstance", http_method="GET")

    def get_chats(self) -> list[dict[str, Any]]:
        data = self._request("getChats", http_method="GET")
        if isinstance(data, list):
            return data
        return []
