from unittest.mock import patch
from uuid import uuid4

import httpx
from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient

from apps.accounts.models import Organization, User
from apps.contacts.models import Contact
from apps.conversations.models import Conversation, Message
from apps.districts.models import District
from apps.orders.models import Order
from apps.whatsapp.models import WhatsAppInstance

from . import assistant
from .models import AssistantMonthlyUsage


@override_settings(OPENAI_API_KEY="synthetic-test-key")
class AssistantTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Titan", slug="assistant-test")
        self.admin = User.objects.create(organization=self.org, phone="+996700000001", role="admin")
        self.employee = User.objects.create(organization=self.org, phone="+996700000002", role="employee")
        self.api = APIClient()
        self.api.force_authenticate(self.admin)
        self.day = timezone.localdate(timezone=assistant.BISHKEK).isoformat()
        self.period = {"start": self.day, "end": self.day}

    def post(self, endpoint, body):
        return self.api.post(
            endpoint, body, HTTP_IDEMPOTENCY_KEY=str(uuid4()), secure=True,
        )

    def provider(self, factory, output):
        endpoint = factory.return_value.__enter__.return_value
        endpoint.post.side_effect = [
            self.response({"input_tokens": 400}),
            self.response({
                "status": "completed",
                "usage": {"input_tokens": 400, "output_tokens": 100,
                          "input_tokens_details": {"cached_tokens": 100}},
                "output": [{"type": "message", "content": [{"type": "output_text", "text": output}]}],
            }),
        ]
        return endpoint

    @staticmethod
    def response(data):
        return httpx.Response(200, json=data, request=httpx.Request("POST", "https://example.invalid"))

    @patch("apps.core.assistant.httpx.Client")
    def test_report_totals_are_scoped_and_calculated_before_ai(self, factory):
        outsider = Organization.objects.create(name="Other", slug="assistant-other")
        for org, total in [(self.org, 40_000), (outsider, 500_000)]:
            Order.objects.create(
                organization=org, number=1, title="Installation", status="completed",
                assignee=self.employee, created_by=self.admin,
                contact=Contact.objects.create(organization=org),
                district=District.objects.create(organization=org, name="District"),
                total_amount=100, final_amount=total, completed_at=timezone.now(),
            )
        url = "/api/v1/assistant/completed-report"
        report = self.api.get(url, self.period, secure=True)
        self.assertEqual(report.data["count"], 1)
        self.assertEqual(report.data["total_amount"], 40_000)
        self.assertEqual(report.data["flagged_count"], 1)
        factory.assert_not_called()
        client = self.provider(factory, "Нужно сверить сумму заказа.")
        report = self.post(url, {**self.period, "focus": "Проверь суммы"})
        self.assertEqual(report.status_code, 200, report.data)
        self.assertEqual(report.data["analysis"], "Нужно сверить сумму заказа.")
        self.assertEqual(report.data["total_amount"], 40_000)
        usage = AssistantMonthlyUsage.objects.get()
        self.assertEqual(usage.spent, 300 * 750 + 100 * 75 + 100 * 4500)
        self.assertEqual(usage.reserved, 0)
        self.assertFalse(client.post.call_args.kwargs["json"]["store"])

    @patch("apps.core.assistant.httpx.Client")
    def test_draft_does_not_create_order_and_rejects_employee(self, factory):
        contact = Contact.objects.create(organization=self.org)
        instance = WhatsAppInstance.objects.create(
            organization=self.org, api_url="https://example.invalid", id_instance="assistant-test",
        )
        chat = Conversation.objects.create(
            organization=self.org, instance=instance, wa_chat_id="123@c.us", contact=contact,
        )
        Message.objects.create(
            organization=self.org, conversation=chat, direction=Message.IN,
            text="Нужно поставить перила за 15000 сом.",
        )
        url = f"/api/v1/assistant/conversations/{chat.pk}/order-draft"
        self.api.force_authenticate(self.employee)
        self.assertEqual(self.post(url, {}).status_code, 403)
        factory.assert_not_called()
        self.api.force_authenticate(self.admin)
        self.provider(factory, '{"title":"Перила","description":"","address":"","total_amount":15000}')
        draft = self.post(url, {})
        self.assertEqual(draft.status_code, 200, draft.data)
        self.assertEqual(draft.data["contact_id"], contact.pk)
        self.assertEqual(draft.data["total_amount"], 15000)
        self.assertFalse(Order.objects.exists())

    @patch("apps.core.assistant.httpx.Client")
    def test_hard_budget_blocks_paid_request(self, factory):
        AssistantMonthlyUsage.objects.create(month=assistant._month(), spent=assistant.BUDGET - 1)
        client = factory.return_value.__enter__.return_value
        client.post.return_value = self.response({"input_tokens": 400})
        result = self.post("/api/v1/assistant/completed-report", self.period)
        self.assertEqual(result.status_code, 429, result.data)
        client.post.assert_called_once()
        self.assertEqual(client.post.call_args.args[0], "responses/input_tokens")
