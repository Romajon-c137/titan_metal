from unittest.mock import patch

import httpx
from django.test import SimpleTestCase

from .client import GreenApiClient
from .config import InstanceCredentials


class GreenApiWhatsAppCheckTests(SimpleTestCase):
    def test_check_whatsapp_sends_normalized_chat_id_and_force_refresh(self):
        client = GreenApiClient(
            creds=InstanceCredentials(
                id_instance="test",
                api_url="https://example.invalid",
                media_url="",
                token="dummy",
                webhook_token="",
                webhook_slug="",
            )
        )
        with patch("apps.whatsapp.client.httpx.Client") as factory:
            request = factory.return_value.__enter__.return_value.request
            request.return_value = httpx.Response(
                200, json={"existsWhatsapp": False}
            )

            self.assertFalse(client.check_whatsapp(phone="+996 (555) 123-456"))
            self.assertEqual(request.call_args.args[0], "POST")
            self.assertEqual(
                request.call_args.kwargs["json"],
                {"chatId": "996555123456@c.us", "force": True},
            )
