from unittest.mock import patch
from uuid import uuid4
from io import StringIO

import httpx
from django.core.management import call_command
from django.test import SimpleTestCase, TestCase, override_settings

from apps.accounts.models import Organization, User
from apps.conversations.models import Conversation, Message

from .config import WazzupCredentials
from .handlers import dispatch
from .models import InboundWebhook, WhatsAppInstance
from .tasks import _finalize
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

    def test_geo_call_and_reply_webhooks_and_repair(self):
        def receive(message_id, kind, **data):
            event = InboundWebhook.objects.create(
                instance=self.instance, type_webhook="wazzup.message",
                status=InboundWebhook.PROCESSED, dedupe_key=message_id,
                payload={"wazzup_event": "message", "data": {
                    "messageId": message_id, "chatId": "996700000001", "type": kind,
                    "dateTime": "2026-10-22T10:00:00.123Z", "status": "inbound", **data,
                }},
            )
            dispatch(event)
            return Message.objects.get(provider_message_id=message_id)

        geo = receive("geo", "geo", text="https://www.google.com/maps?q=42.87,74.59")
        call = receive("call", "missing_call")
        reply = receive("reply", "text", text="Reply", quotedMessage={"messageId": "geo"})
        self.assertEqual(geo.payload["latitude"], 42.87)
        self.assertEqual(geo.payload["longitude"], 74.59)
        self.assertEqual(geo.provider_timestamp.microsecond, 123000)
        self.assertEqual(call.payload["call_status"], "missed")
        self.assertEqual(reply.quoted_id, geo.id)

        Message.objects.filter(pk__in=[geo.pk, call.pk]).update(text="", payload={})
        output = StringIO()
        call_command("repair_wazzup_history", stdout=output)
        self.assertIn("locations=1, missed_calls=1", output.getvalue())
        geo.refresh_from_db()
        self.assertEqual(geo.text, "")
        call_command("repair_wazzup_history", "--apply", stdout=StringIO())
        geo.refresh_from_db()
        call.refresh_from_db()
        self.assertEqual(geo.payload["latitude"], 42.87)
        self.assertEqual(call.payload["call_status"], "missed")

    def test_echo_before_send_response_preserves_crm_message_and_replies(self):
        conversation = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="996700000001@c.us"
        )
        user = User.objects.create(organization=self.org, phone="+996700000008", role="admin")
        crm = Message.objects.create(
            organization=self.org, conversation=conversation, direction=Message.OUT,
            sender_user=user, text="sent", status="sending",
        )
        echo = Message.objects.create(
            organization=self.org, conversation=conversation, direction=Message.OUT,
            provider_message_id="echo", text="sent", status="delivered",
        )
        reply = Message.objects.create(
            organization=self.org, conversation=conversation, direction=Message.IN, quoted=echo,
        )

        _finalize(crm, "echo")

        crm.refresh_from_db()
        reply.refresh_from_db()
        self.assertEqual(crm.provider_message_id, "echo")
        self.assertEqual(crm.sender_user_id, user.id)
        self.assertEqual(crm.status, "delivered")
        self.assertEqual(reply.quoted_id, crm.id)
        self.assertFalse(Message.objects.filter(pk=echo.pk).exists())

    def test_group_chat_keeps_provider_id_and_never_creates_a_phone_contact(self):
        event = InboundWebhook.objects.create(
            instance=self.instance, type_webhook="wazzup.message",
            status=InboundWebhook.PROCESSED, dedupe_key="group",
            payload={"wazzup_event": "message", "data": {
                "messageId": "group-message", "chatId": "123456789",
                "chatType": "whatsgroup", "type": "text", "text": "Group message",
            }},
        )
        dispatch(event)
        group = Conversation.objects.get(wa_chat_id="123456789")
        self.assertEqual(group.kind, "group")
        self.assertIsNone(group.contact_id)
        Conversation.objects.filter(pk=group.pk).update(kind="private")
        call_command("repair_wazzup_history", "--apply", stdout=StringIO())
        group.refresh_from_db()
        self.assertEqual(group.kind, "group")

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
