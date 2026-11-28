from unittest.mock import patch
from uuid import uuid4

import httpx
from django.test import SimpleTestCase, TestCase, override_settings

from apps.accounts.models import Organization
from apps.conversations.models import Conversation, Message

from .config import WazzupCredentials
from .handlers import dispatch
from .models import InboundWebhook, WhatsAppInstance
from .wazzup import WazzupClient


class WazzupClientTests(SimpleTestCase):
    def test_sends_private_text_with_idempotency_key(self):
        client = WazzupClient(WazzupCredentials("https://api.example/v3", "secret", "channel"))
        with patch("apps.whatsapp.wazzup.httpx.Client") as factory:
            request = factory.return_value.__enter__.return_value.request
            request.return_value = httpx.Response(201, json={"messageId": "provider-id"})
            result = client.send_message(
                chat_id="996700000001@c.us", message="hello", crm_message_id="crm-id"
            )
        self.assertEqual(result, "provider-id")
        self.assertEqual(request.call_args.kwargs["json"]["chatId"], "996700000001")
        self.assertEqual(request.call_args.kwargs["json"]["crmMessageId"], "crm-id")
        self.assertEqual(request.call_args.kwargs["headers"]["Authorization"], "Bearer secret")



@override_settings(ROOT_URLCONF="config.urls")
class WazzupWebhookTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Test", slug="wazzup-test")
        self.channel_id = uuid4()
        self.instance = WhatsAppInstance.objects.create(
            organization=self.org,
            id_instance="green-fallback",
            api_url="https://green.example",
            provider=WhatsAppInstance.WAZZUP,
            wazzup_channel_id=self.channel_id,
        )
        self.url = f"/api/v1/integrations/wazzup/{self.instance.webhook_slug}/webhook"

    @patch.dict("os.environ", {"WAZZUP_API_KEY": "secret"})
    def test_accepts_wazzup_crm_key_header(self):
        response = self.client.post(
            self.url,
            {"test": True},
            content_type="application/json",
            HTTP_AUTHORIZATION="Bearer separate-crm-key",
            secure=True,
        )
        self.assertEqual(response.status_code, 200)

    @patch("apps.whatsapp.tasks.process_inbound_webhook.delay")
    @patch.dict("os.environ", {"WAZZUP_API_KEY": "secret"})
    def test_persists_each_message_and_dispatches_it(self, delay):
        payload = {
            "messages": [{
                "messageId": "message-1",
                "channelId": str(self.channel_id),
                "chatType": "whatsapp",
                "chatId": "996700000001",
                "dateTime": "2026-10-22T10:00:00.000Z",
                "type": "text",
                "status": "inbound",
                "text": "hello",
                "isEcho": False,
                "contact": {"name": "Customer"},
            }]
        }
        with self.captureOnCommitCallbacks(execute=True):
            response = self.client.post(
                self.url,
                payload,
                content_type="application/json",
                HTTP_AUTHORIZATION="Bearer secret",
                secure=True,
            )
        self.assertEqual(response.status_code, 200)
        webhook = InboundWebhook.objects.get()
        dispatch(webhook)
        message = Message.objects.get(provider_message_id="message-1")
        self.assertEqual(message.text, "hello")
        self.assertEqual(message.direction, Message.IN)
        self.assertEqual(message.conversation.wa_chat_id, "996700000001@c.us")
        delay.assert_called_once_with(webhook.id)

    @patch.dict("os.environ", {"WAZZUP_API_KEY": "secret"})
    def test_test_probe_returns_ok(self):
        response = self.client.post(
            self.url, {"test": True}, content_type="application/json", secure=True
        )
        self.assertEqual(response.status_code, 200)

    def test_status_event_updates_existing_message(self):
        conversation = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="996700000001@c.us"
        )
        message = Message.objects.create(
            organization=self.org,
            conversation=conversation,
            direction=Message.OUT,
            provider_message_id="message-1",
            status="sent",
        )
        webhook = InboundWebhook.objects.create(
            instance=self.instance,
            type_webhook="wazzup.status",
            dedupe_key="x" * 64,
            payload={"wazzup_event": "status", "data": {"messageId": "message-1", "status": "read"}},
        )
        dispatch(webhook)
        message.refresh_from_db()
        self.assertEqual(message.status, "read")

    def test_bad_contact_status_marks_recipient_as_not_registered(self):
        conversation = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="996700000002@c.us"
        )
        message = Message.objects.create(
            organization=self.org,
            conversation=conversation,
            direction=Message.OUT,
            provider_message_id="bad-contact-message",
            status="sent",
        )
        webhook = InboundWebhook.objects.create(
            instance=self.instance,
            type_webhook="wazzup.status",
            dedupe_key="b" * 64,
            payload={
                "wazzup_event": "status",
                "data": {
                    "messageId": "bad-contact-message",
                    "status": "failed",
                    "error": {"code": "BAD_CONTACT"},
                },
            },
        )
        dispatch(webhook)
        message.refresh_from_db()
        self.assertEqual(message.status, "failed")
        self.assertEqual(message.payload["send_error_code"], "recipient_not_registered")
