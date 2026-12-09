from uuid import uuid4

from django.test import TestCase
from django.utils import timezone
from rest_framework.test import APIClient

from apps.accounts.models import Device, Organization, User
from apps.accounts.tokens import issue_tokens
from apps.contacts.models import Contact
from apps.conversations.models import Conversation, Message
from apps.districts.models import District
from apps.orders.models import Order, OrderRequest
from apps.whatsapp.models import WhatsAppInstance

from .models import Event


class AndroidNotificationTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Titan", slug="android-notifications")
        self.admin = User.objects.create(phone="+996555111111", organization=self.org, role="admin")
        self.employee = User.objects.create(
            phone="+996555222222", organization=self.org, role="employee", work_group="primary"
        )
        self.device = Device.objects.create(
            user=self.employee, device_id=uuid4(), platform="android", verified_at=timezone.now()
        )
        self.access = issue_tokens(self.employee, self.device.device_id)["access"]
        self.district = District.objects.create(organization=self.org, name="District")
        self.contact = Contact.objects.create(organization=self.org, display_name="Client")
        self.instance = WhatsAppInstance.objects.create(
            organization=self.org, id_instance="notification-test", api_url="https://example.invalid"
        )
        self.client = APIClient()

    def register(self):
        response = self.client.post(
            "/api/v1/notifications/android/register",
            HTTP_AUTHORIZATION=f"Bearer {self.access}", secure=True,
        )
        self.assertEqual(response.status_code, 200, response.data)
        return response.data

    def feed(self, registration, cursor=None):
        return self.client.get(
            "/api/v1/notifications/android/feed",
            {"after": registration["cursor"] if cursor is None else cursor},
            HTTP_AUTHORIZATION=f"Bearer {registration['token']}", secure=True,
        )

    def event(self, seq, event_type, **data):
        Event.objects.create(
            organization=self.org, seq=seq, type=event_type, data=data, to_all=True
        )

    def order(self, number, **fields):
        return Order.objects.create(
            organization=self.org, district=self.district, contact=self.contact,
            title="Work", number=number, created_by=self.admin, **fields,
        )

    def test_feed_respects_work_group_chat_access_and_request_owner(self):
        registration = self.register()
        private_chat = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="private@c.us"
        )
        assigned_chat = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="assigned@c.us"
        )
        new_order = self.order(1)
        other_group = self.order(2, work_group="street")
        assigned_order = self.order(
            3, assignee=self.employee, status="in_progress", conversation_id=assigned_chat.pk
        )
        hidden_message = Message.objects.create(
            conversation=private_chat, organization=self.org, direction=Message.IN
        )
        incoming = Message.objects.create(
            conversation=assigned_chat, organization=self.org, direction=Message.IN
        )
        outgoing = Message.objects.create(
            conversation=assigned_chat, organization=self.org, direction=Message.OUT
        )
        req = OrderRequest.objects.create(
            organization=self.org, author=self.employee, order=assigned_order, kind="release"
        )
        self.event(1, "order.created", order_id=new_order.pk)
        self.event(2, "order.created", order_id=other_group.pk)
        self.event(3, "order.assigned", order_id=assigned_order.pk, actor_id=self.admin.pk)
        self.event(4, "message.created", message_id=hidden_message.pk)
        self.event(5, "message.created", message_id=incoming.pk)
        self.event(6, "message.created", message_id=outgoing.pk)
        self.event(7, "order_request.resolved", request_id=req.pk, status="approved")
        response = self.feed(registration)
        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual([item["id"] for item in response.data["results"]], [1, 3, 5, 7])
        self.assertEqual(response.data["cursor"], 7)
        self.assertEqual(self.feed(registration, cursor=7).data["results"], [])

    def test_token_is_revoked_and_cannot_authenticate_to_normal_api(self):
        registration = self.register()
        denied = self.client.get(
            "/api/v1/me", secure=True,
            HTTP_AUTHORIZATION=f"Bearer {registration['token']}",
        )
        self.assertEqual(denied.status_code, 401)
        replacement = self.register()
        self.assertEqual(self.feed(registration).status_code, 401)
        self.employee.bump_token_version()
        self.assertEqual(self.feed(replacement).status_code, 401)
