from unittest.mock import patch

from django.test import TestCase, override_settings
from django.utils import timezone
from rest_framework.test import APIClient
from apps.accounts.models import Organization, User
from apps.conversations.models import Conversation, Message
from apps.conversations.selectors import conversation_list, conversation_title
from apps.core.errors import Forbidden, NotFound, ValidationFailed
from apps.whatsapp.models import WhatsAppInstance
from apps.whatsapp.handlers import _incoming_message
from .services import create_contact, contact_from_chat, update_contact


class ContactWorkflowTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Test", slug="contact-test")
        self.actor = User.objects.create(organization=self.org, phone="+996700000011", role="admin")
        self.instance = WhatsAppInstance.objects.create(
            organization=self.org, id_instance="contacts-test", api_url="https://example.invalid"
        )
        self.conv = Conversation.objects.create(
            organization=self.org,
            instance=self.instance,
            wa_chat_id="996990373761@c.us",
            kind="private",
        )

    def test_contact_from_chat_is_idempotent_and_reuses_existing_phone(self):
        existing = create_contact(actor=self.actor, display_name="Client", phone="+996990373761")
        first = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        second = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        self.assertEqual(first.pk, existing.pk)
        self.assertEqual(first.pk, second.pk)
        self.conv.refresh_from_db()
        self.assertEqual(self.conv.contact_id, first.pk)

    def test_admin_can_load_contact_for_editing(self):
        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        client = APIClient()
        client.force_authenticate(self.actor)

        response = client.get(f"/api/v1/contacts/{contact.id}", secure=True)

        self.assertEqual(response.status_code, 200, response.data)
        self.assertEqual(response.data["id"], contact.id)
        self.assertEqual(response.data["display_name"], contact.display_name)

    def test_employee_cannot_load_contact_edit_endpoint(self):
        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        employee = User.objects.create(
            organization=self.org, phone="+996700000099", role="employee"
        )
        client = APIClient()
        client.force_authenticate(employee)

        response = client.get(f"/api/v1/contacts/{contact.id}", secure=True)

        self.assertEqual(response.status_code, 403)

    def test_available_whatsapp_contact_creates_openable_chat(self):
        contact = create_contact(
            actor=self.actor,
            display_name="Новый клиент",
            phone="+996555123456",
            create_whatsapp_chat=True,
        )
        conversation = Conversation.objects.get(contact=contact)
        self.assertEqual(conversation.wa_chat_id, "996555123456@c.us")
        self.assertEqual(conversation.title, "Новый клиент")
        self.assertEqual(contact.phones.get().wa_chat_id, conversation.wa_chat_id)

    @override_settings(GREEN_API_OTP_INSTANCE="GREENCHECKER")
    @patch.dict(
        "os.environ",
        {
            "GREEN_API_INSTANCE_GREENCHECKER_TOKEN": "secret",
            "GREEN_API_INSTANCE_GREENCHECKER_URL": "https://green.invalid",
        },
    )
    @patch("apps.contacts.views.GreenApiClient.check_whatsapp", return_value=True)
    def test_wazzup_uses_green_service_account_for_number_check(self, check_whatsapp):
        self.instance.provider = WhatsAppInstance.WAZZUP
        self.instance.save(update_fields=["provider"])
        client = APIClient()
        client.force_authenticate(self.actor)

        response = client.post(
            "/api/v1/contacts/check-whatsapp",
            {"phone": "+996550998609"},
            format="json",
            secure=True,
        )

        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["status"], "available")
        self.assertIs(response.data["exists_whatsapp"], True)
        check_whatsapp.assert_called_once_with(phone="+996550998609")

    def test_manual_name_survives_new_whatsapp_profile_name(self):
        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        update_contact(
            actor=self.actor, contact_id=contact.id, display_name="Мой клиент", note="Замер стекла"
        )
        _incoming_message(
            self.instance,
            {
                "typeWebhook": "incomingMessageReceived",
                "idMessage": "renamed-peer",
                "timestamp": int(timezone.now().timestamp()),
                "senderData": {
                    "chatId": self.conv.wa_chat_id,
                    "sender": self.conv.wa_chat_id,
                    "senderName": "Profile name",
                },
                "messageData": {
                    "typeMessage": "textMessage",
                    "textMessageData": {"textMessage": "Hello"},
                },
            },
        )
        conv = conversation_list(self.actor).get(pk=self.conv.pk)
        self.assertEqual(conversation_title(conv), "Мой клиент")
        contact.refresh_from_db()
        self.assertEqual(contact.note, "Замер стекла")

    def test_patch_phone_updates_primary_phone_and_private_chat_address(self):
        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        client = APIClient()
        client.force_authenticate(self.actor)

        response = client.patch(
            f"/api/v1/contacts/{contact.id}",
            {"phone": "+996555777888"},
            format="json",
            secure=True,
            HTTP_IDEMPOTENCY_KEY="00000000-0000-4000-8000-000000000003",
        )

        self.assertEqual(response.status_code, 200, response.data)
        contact.refresh_from_db()
        self.conv.refresh_from_db()
        primary = contact.phones.get(is_primary=True)
        self.assertEqual(primary.e164, "+996555777888")
        self.assertEqual(primary.wa_chat_id, "996555777888@c.us")
        self.assertEqual(self.conv.wa_chat_id, "996555777888@c.us")

    def test_other_organization_cannot_edit_contact(self):
        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        other_org = Organization.objects.create(name="Other", slug="other-contact")
        other = User.objects.create(organization=other_org, phone="+996700000012", role="admin")
        with self.assertRaises(NotFound):
            update_contact(actor=other, contact_id=contact.id, display_name="No")

    def test_employee_cannot_edit_client(self):
        employee = User.objects.create(
            organization=self.org, phone="+996700000013", role="employee"
        )
        with self.assertRaises(Forbidden):
            contact_from_chat(actor=employee, conversation_id=self.conv.id)

    def test_group_cannot_be_used_as_private_client(self):
        self.conv.kind = "group"
        self.conv.wa_chat_id = "123@g.us"
        self.conv.save()
        with self.assertRaises(ValidationFailed):
            contact_from_chat(actor=self.actor, conversation_id=self.conv.id)

    def test_order_rejects_chat_of_another_client(self):
        from apps.districts.models import District
        from apps.orders.services import create_order
        from apps.orders.models import Order

        contact = contact_from_chat(actor=self.actor, conversation_id=self.conv.id)
        district = District.objects.create(organization=self.org, name="Test")
        another = create_contact(actor=self.actor, display_name="Another", phone="+996700000014")
        with self.assertRaises(ValidationFailed):
            create_order(
                actor=self.actor,
                title="Wrong",
                district_id=district.id,
                address="Test",
                contact_id=another.id,
                conversation_id=self.conv.id,
            )
        self.assertEqual(Order.objects.count(), 0)
        order = create_order(
            actor=self.actor,
            title="Correct",
            district_id=district.id,
            address="Test",
            contact_id=contact.id,
            conversation_id=self.conv.id,
        )
        self.assertEqual(order.conversation_id, self.conv.id)


class OfflineCustomerOrderTests(TestCase):
    def test_create_contact_and_order_without_whatsapp_account_or_conversation(self):
        from apps.districts.models import District
        from apps.orders.services import create_order
        from apps.contacts.services import create_contact
        from apps.contacts.serializers import ContactSerializer
        from apps.orders.serializers import serialize_order
        org = Organization.objects.create(name="Offline", slug="offline")
        admin = User.objects.create(organization=org, phone="+996700000001", role="admin")
        district = District.objects.create(organization=org, name="Ош")
        contact = create_contact(actor=admin, display_name="Посетитель", phone="+996990373761")
        self.assertFalse(ContactSerializer(contact).data["phones"][0]["has_whatsapp_chat"])
        order = create_order(actor=admin, title="Монтаж", district_id=district.id, address="Ош", contact_id=contact.pk)
        self.assertEqual(order.contact_id, contact.pk)
        self.assertIsNone(order.conversation_id)
        self.assertIsNone(serialize_order(admin, order)["conversation_id"])
