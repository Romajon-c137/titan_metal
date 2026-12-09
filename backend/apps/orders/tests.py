from django.test import TestCase

from apps.accounts.enums import MasterGroup
from apps.accounts.models import Organization, User
from apps.contacts.models import Contact
from apps.contacts.selectors import visible_contacts
from apps.conversations.models import Conversation
from apps.conversations.policy import visible_conversations
from apps.core.errors import Conflict, Forbidden, NotFound, ValidationFailed
from apps.districts.models import District
from apps.whatsapp.models import WhatsAppInstance

from . import request_services, services
from .models import Order
from .selectors import visible_orders
from .serializers import serialize_order


class EmployeeAccessTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Access", slug="access")
        self.admin = User.objects.create(organization=self.org, phone="+996700000001", role="admin")
        self.employee = User.objects.create(
            organization=self.org, phone="+996700000002", role="employee"
        )
        self.contact = Contact.objects.create(organization=self.org, display_name="Client")
        self.district = District.objects.create(organization=self.org, name="District")
        instance = WhatsAppInstance.objects.create(
            organization=self.org, id_instance="access", api_url="https://example.invalid"
        )
        self.chat = Conversation.objects.create(
            organization=self.org, instance=instance, wa_chat_id="client@c.us"
        )
        self.order = Order.objects.create(
            organization=self.org,
            number=1,
            title="Work",
            district=self.district,
            contact=self.contact,
            address="Address",
            created_by=self.admin,
            conversation_id=self.chat.id,
        )

    def test_chat_and_contact_access_follow_active_order(self):
        self.assertFalse(visible_conversations(self.employee).exists())
        self.assertFalse(visible_contacts(self.employee).exists())
        services.take_order(actor=self.employee, order_id=self.order.id)
        self.assertEqual(
            list(visible_conversations(self.employee).values_list("id", flat=True)), [self.chat.id]
        )
        self.assertEqual(
            list(visible_contacts(self.employee).values_list("id", flat=True)), [self.contact.id]
        )
        self.order.refresh_from_db()
        self.assertEqual(
            serialize_order(self.employee, self.order)["conversation_id"], self.chat.id
        )
        self.order.status = "review"
        self.order.save()
        self.assertFalse(visible_conversations(self.employee).exists())
        self.assertFalse(visible_contacts(self.employee).exists())
        self.assertIsNone(serialize_order(self.employee, self.order)["conversation_id"])
        self.assertEqual(serialize_order(self.admin, self.order)["conversation_id"], self.chat.id)

    def test_new_orders_are_visible_only_to_the_selected_group(self):
        street_employee = User.objects.create(
            organization=self.org,
            phone="+996700000009",
            role="employee",
            work_group=MasterGroup.STREET,
        )
        self.order.work_group = MasterGroup.STREET
        self.order.save(update_fields=["work_group"])

        self.assertFalse(visible_orders(self.employee).filter(pk=self.order.id).exists())
        self.assertTrue(visible_orders(street_employee).filter(pk=self.order.id).exists())
        with self.assertRaises(NotFound):
            services.take_order(actor=self.employee, order_id=self.order.id)

    def test_admin_can_assign_only_an_employee_from_the_order_group(self):
        street_employee = User.objects.create(
            organization=self.org,
            phone="+996700000008",
            role="employee",
            work_group=MasterGroup.STREET,
        )
        self.order.work_group = MasterGroup.STREET
        self.order.save(update_fields=["work_group"])

        with self.assertRaises(ValidationFailed):
            services.assign_order(
                actor=self.admin, order_id=self.order.id, assignee_id=self.employee.id
            )
        services.assign_order(
            actor=self.admin, order_id=self.order.id, assignee_id=street_employee.id
        )
        self.order.refresh_from_db()
        self.assertEqual(self.order.assignee_id, street_employee.id)

    def test_admin_can_unassign_without_a_reason(self):
        from rest_framework.test import APIClient

        services.take_order(actor=self.employee, order_id=self.order.id)
        client = APIClient()
        client.force_authenticate(self.admin)
        response = client.post(
            f"/api/v1/orders/{self.order.id}/unassign",
            HTTP_X_FORWARDED_PROTO="https",
            HTTP_IDEMPOTENCY_KEY="718b6ce9-0ab8-4735-b1bb-ee2678d97bfe",
        )

        self.assertEqual(response.status_code, 200, response.data)
        self.order.refresh_from_db()
        self.assertEqual(self.order.status, "new")
        self.assertIsNone(self.order.assignee_id)

    def test_employee_cannot_cancel_or_edit_and_request_needs_admin_approval(self):
        services.take_order(actor=self.employee, order_id=self.order.id)
        with self.assertRaises(Forbidden):
            services.cancel_order(actor=self.employee, order_id=self.order.id, reason="Cancel")
        with self.assertRaises(Forbidden):
            services.edit_order(
                actor=self.employee, order_id=self.order.id, version=2, address="Changed"
            )
        req = request_services.create_request(
            actor=self.employee, order_id=self.order.id, kind="cancel", comment="Please cancel"
        )
        self.order.refresh_from_db()
        self.assertEqual(self.order.status, "in_progress")
        with self.assertRaises(Forbidden):
            request_services.approve_request(actor=self.employee, request_id=req.id)
        other_org = Organization.objects.create(name="Other", slug="other")
        other_admin = User.objects.create(
            organization=other_org, phone="+996700000003", role="admin"
        )
        with self.assertRaises(NotFound):
            request_services.approve_request(actor=other_admin, request_id=req.id)
        with self.assertRaises(ValidationFailed):
            request_services.approve_request(actor=self.admin, request_id=req.id)
        request_services.approve_request(
            actor=self.admin, request_id=req.id, cancel_action="delete"
        )
        self.order.refresh_from_db()
        self.assertEqual(self.order.status, "cancelled")

    def test_admin_can_move_cancel_request_back_to_new(self):
        from django.utils import timezone

        services.take_order(actor=self.employee, order_id=self.order.id)
        req = request_services.create_request(
            actor=self.employee,
            order_id=self.order.id,
            kind="cancel",
            comment="Вернуть заказ другому мастеру",
        )
        self.order.status = "review"
        self.order.submitted_at = timezone.now()
        self.order.final_amount = 12000
        self.order.save(update_fields=["status", "submitted_at", "final_amount"])

        request_services.approve_request(
            actor=self.admin, request_id=req.id, cancel_action="move_to_new"
        )

        self.order.refresh_from_db()
        req.refresh_from_db()
        self.assertEqual(self.order.status, "new")
        self.assertIsNone(self.order.assignee_id)
        self.assertIsNone(self.order.taken_at)
        self.assertIsNone(self.order.submitted_at)
        self.assertIsNone(self.order.final_amount)
        self.assertEqual(req.status, "approved")
        self.assertEqual(req.resolution_comment, "Заказ возвращён в «Новые»")

    def test_busy_employee_cannot_take_another_order(self):
        services.take_order(actor=self.employee, order_id=self.order.id)
        second = Order.objects.create(
            organization=self.org,
            number=2,
            title="Other work",
            district=self.district,
            contact=self.contact,
            address="Address",
            created_by=self.admin,
        )
        with self.assertRaises(Conflict):
            services.take_order(actor=self.employee, order_id=second.id)
        second.refresh_from_db()
        self.assertEqual(second.status, "new")

    def test_admin_can_attach_photo_to_new_unassigned_order(self):
        import base64
        from tempfile import TemporaryDirectory

        from django.core.files.uploadedfile import SimpleUploadedFile
        from django.test import override_settings
        from rest_framework.test import APIClient

        png = base64.b64decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aOioAAAAASUVORK5CYII="
        )
        with (
            TemporaryDirectory() as media,
            override_settings(MEDIA_ROOT=media, ALLOWED_HOSTS=["testserver"]),
        ):
            client = APIClient()
            client.force_authenticate(self.admin)
            response = client.post(
                f"/api/v1/orders/{self.order.id}/attachments",
                {
                    "kind": "photo",
                    "file": SimpleUploadedFile("task.png", png, content_type="image/png"),
                },
                format="multipart",
                secure=True,
            )
            self.assertEqual(response.status_code, 201, response.data)
            listed = client.get(
                f"/api/v1/orders/{self.order.id}/attachments?kind=photo", secure=True
            )
            self.assertEqual(listed.status_code, 200)
            self.assertEqual(listed.data["results"][0]["id"], response.data["id"])
            self.assertEqual(self.order.attachments.count(), 1)
            self.order.refresh_from_db()
            self.assertEqual(self.order.status, "new")
            self.assertIsNone(self.order.assignee_id)

    def test_employee_cannot_read_photos_before_taking_order(self):
        from django.test import override_settings
        from rest_framework.test import APIClient

        with override_settings(ALLOWED_HOSTS=["testserver"]):
            client = APIClient()
            client.force_authenticate(self.employee)
            response = client.get(f"/api/v1/orders/{self.order.id}/attachments", secure=True)
            self.assertEqual(response.status_code, 403)
            services.take_order(actor=self.employee, order_id=self.order.id)
            response = client.get(f"/api/v1/orders/{self.order.id}/attachments", secure=True)
            self.assertEqual(response.status_code, 200)

    def test_admin_edit_updates_fields_and_preserves_optimistic_version(self):
        updated = services.edit_order(
            actor=self.admin,
            order_id=self.order.id,
            version=1,
            title="Updated work",
            description="Details",
            address="New address",
            total_amount=5000,
            advance_amount=1000,
            employee_amount=2500,
        )
        self.assertEqual(updated.version, 2)
        self.assertEqual(updated.title, "Updated work")
        self.assertEqual(updated.address, "New address")
        self.assertEqual(updated.total_amount, 5000)
        with self.assertRaises(Conflict):
            services.edit_order(
                actor=self.admin, order_id=self.order.id, version=1, title="Stale edit"
            )
        self.order.refresh_from_db()
        self.assertEqual(self.order.title, "Updated work")

    def test_changing_order_client_clears_old_chat_and_rejects_mismatched_chat(self):
        contact = Contact.objects.create(organization=self.org, display_name="New client")
        with self.assertRaises(ValidationFailed):
            services.edit_order(
                actor=self.admin,
                order_id=self.order.id,
                version=1,
                contact_id=contact.id,
                conversation_id=self.chat.id,
            )
        self.order.refresh_from_db()
        self.assertEqual(self.order.contact_id, self.contact.id)
        updated = services.edit_order(
            actor=self.admin, order_id=self.order.id, version=1, contact_id=contact.id
        )
        self.assertEqual(updated.contact_id, contact.id)
        self.assertIsNone(updated.conversation_id)


class CompletionWorkflowTests(TestCase):
    def setUp(self):
        EmployeeAccessTests.setUp(self)
        from apps.contacts.models import ContactPhone

        from .models_attachments import OrderAttachment

        self.phone = "+996700000099"
        ContactPhone.objects.create(
            organization=self.org, contact=self.contact, e164=self.phone, is_primary=True
        )
        self.chat.wa_chat_id = self.phone[1:] + "@c.us"
        self.chat.contact = self.contact
        self.chat.last_message_preview = "Телефон " + self.phone
        self.chat.save()
        services.take_order(actor=self.employee, order_id=self.order.id)
        self.order.refresh_from_db()
        self.report = OrderAttachment.objects.create(
            organization=self.org,
            order=self.order,
            kind="report",
            file="test-report.jpg",
            created_by=self.employee,
        )

    def test_portsip_number_disclosed_only_for_allowed_active_chat(self):
        from rest_framework.test import APIClient

        client = APIClient()
        client.force_authenticate(self.employee)
        url = f"/api/v1/conversations/{self.chat.id}/call-target"
        response = client.get(url, secure=True)
        self.assertEqual(response.status_code, 200, str(response.data))
        self.assertEqual(response.data["mode"], "zoiper")
        self.assertEqual(response.data["phone"], self.phone)
        self.assertEqual(response["Cache-Control"], "no-store, private")
        self.order.status = "review"
        self.order.save()
        self.assertEqual(client.get(url, secure=True).status_code, 404)
        client.force_authenticate(self.admin)
        self.assertEqual(client.get(url, secure=True).status_code, 200)
        self.chat.kind = "group"
        self.chat.save()
        self.assertEqual(client.get(url, secure=True).status_code, 422)

    def test_employee_with_extension_uses_masked_pbx_callback(self):
        import tempfile
        from pathlib import Path
        from django.test import override_settings
        from rest_framework.test import APIClient

        self.employee.pbx_extension = "202"
        self.employee.save(update_fields=["pbx_extension"])
        client = APIClient()
        client.force_authenticate(self.employee)
        url = f"/api/v1/conversations/{self.chat.id}/call-target"
        with tempfile.TemporaryDirectory() as directory:
            outgoing = Path(directory, "outgoing")
            temporary = Path(directory, "tmp")
            outgoing.mkdir()
            temporary.mkdir()
            with override_settings(PBX_OUTGOING_SPOOL=outgoing, PBX_TMP_SPOOL=temporary):
                plan = client.get(url, secure=True)
                self.assertEqual(plan.data, {"mode": "pbx_callback", "phone": ""})
                response = client.post(
                    url,
                    {},
                    format="json",
                    secure=True,
                    HTTP_IDEMPOTENCY_KEY="00000000-0000-4000-8000-000000000202",
                )
                self.assertEqual(response.status_code, 202, str(response.data))
                call_file = next(outgoing.iterdir()).read_text()
        self.assertIn("Channel: PJSIP/202", call_file)
        self.assertIn("CallerID: CRM Client <600>", call_file)
        self.assertIn("Extension: 996700000099", call_file)

    def test_employee_submits_report_and_admin_sets_final_amount(self):
        from .request_selectors import pending_count

        order = services.submit_order(
            actor=self.employee, order_id=self.order.id, report_ids=[self.report.id]
        )
        self.assertEqual(order.status, "review")
        self.assertIsNone(order.final_amount)
        self.assertEqual(order.total_amount, 0)
        self.assertIsNone(order.transitions.latest("id").changes)
        self.assertEqual(pending_count(self.admin), 1)
        self.assertEqual(pending_count(self.employee), 0)
        order = services.approve_order(actor=self.admin, order_id=order.id, final_amount=12500)
        self.assertEqual(order.status, "completed")
        self.assertEqual(order.final_amount, 12500)
        self.assertEqual(order.transitions.latest("id").changes, {"final_amount": 12500})
        self.assertEqual(pending_count(self.admin), 0)

    def test_admin_can_approve_in_progress_order(self):
        self.assertIn("approve", serialize_order(self.admin, self.order)["allowed_actions"])
        order = services.approve_order(
            actor=self.admin, order_id=self.order.id, final_amount=7700
        )
        self.assertEqual(order.status, "completed")
        self.assertEqual(order.final_amount, 7700)
        self.assertIsNotNone(order.completed_at)

    def test_completed_search_runs_before_pagination_and_ignores_other_filters(self):
        from rest_framework.test import APIClient

        self.order.description = "Редкий текст гидроизоляции"
        self.order.save(update_fields=["description"])
        services.approve_order(actor=self.admin, order_id=self.order.id, final_amount=12500)
        other_district = District.objects.create(organization=self.org, name="Другой район")
        other_contact = Contact.objects.create(
            organization=self.org, display_name="Другой клиент"
        )
        for number in range(2, 27):
            Order.objects.create(
                organization=self.org,
                number=number,
                title=f"Обычный заказ {number}",
                district=self.district,
                contact=other_contact,
                created_by=self.admin,
                assignee=self.employee,
                status="completed",
            )

        client = APIClient()
        client.force_authenticate(self.admin)
        for query in ("гидроизоляции", "12500"):
            response = client.get(
                "/api/v1/orders",
                {
                    "status": "completed",
                    "query": query,
                    "district_id": other_district.id,
                    "assignee": "999999",
                },
                secure=True,
            )
            self.assertEqual(response.status_code, 200, str(response.data))
            self.assertEqual(
                [item["id"] for item in response.data["results"]], [self.order.id]
            )
        phone_response = client.get(
            "/api/v1/orders",
            {"status": "completed", "query": "700000099"},
            secure=True,
        )
        self.assertIn(
            self.order.id,
            [item["id"] for item in phone_response.data["results"]],
        )

    def test_transition_history_serializes_actor(self):
        from rest_framework.test import APIClient

        client = APIClient()
        client.force_authenticate(self.admin)
        response = client.get(f"/api/v1/orders/{self.order.id}/transitions")
        self.assertEqual(response.status_code, 200, str(response.data))
        self.assertEqual(response.data["results"][0]["actor"]["id"], self.employee.id)

    def test_conversation_endpoint_requires_auth_and_is_idempotent(self):
        from rest_framework.test import APIClient
        from apps.conversations.models import Message

        self.order.conversation = None
        self.order.save(update_fields=["conversation_id", "updated_at"])
        url = f"/api/v1/orders/{self.order.id}/conversation"
        anonymous = APIClient().post(url, {}, format="json", secure=True)
        self.assertEqual(anonymous.status_code, 401)

        client = APIClient()
        client.force_authenticate(self.admin)
        message_count = Message.objects.count()
        first = client.post(
            url,
            {},
            format="json",
            secure=True,
            HTTP_IDEMPOTENCY_KEY="00000000-0000-4000-8000-000000000001",
        )
        second = client.post(
            url,
            {},
            format="json",
            secure=True,
            HTTP_IDEMPOTENCY_KEY="00000000-0000-4000-8000-000000000002",
        )
        self.assertEqual(first.status_code, 200, str(first.data))
        self.assertEqual(second.status_code, 200, str(second.data))
        self.assertEqual(first.data, {"conversation_id": self.chat.id})
        self.assertEqual(second.data, first.data)
        self.order.refresh_from_db()
        self.chat.refresh_from_db()
        self.assertEqual(self.order.conversation_id, self.chat.id)
        self.assertEqual(self.chat.contact_id, self.contact.id)
        self.assertEqual(Message.objects.count(), message_count)

    def test_invalid_report_id_cannot_bypass_photo_requirement(self):
        self.report.delete()
        with self.assertRaises(ValidationFailed):
            services.submit_order(actor=self.employee, order_id=self.order.id, report_ids=[999999])
        self.order.refresh_from_db()
        self.assertEqual(self.order.status, "in_progress")
        self.assertIsNone(self.order.final_amount)

    def test_zero_amount_is_explicit_and_returned_report_can_be_resubmitted(self):
        services.submit_order(actor=self.employee, order_id=self.order.id)
        services.return_order(
            actor=self.admin, order_id=self.order.id, reason="Исправьте отчёт", to_pool=False
        )
        result = services.submit_order(actor=self.employee, order_id=self.order.id)
        self.assertIsNone(result.final_amount)
        result = services.approve_order(actor=self.admin, order_id=self.order.id, final_amount=0)
        self.assertEqual(result.final_amount, 0)

    def test_employee_receives_no_client_phone_metadata(self):
        from rest_framework.test import APIClient

        from apps.conversations.models import Message

        Message.objects.create(
            organization=self.org,
            conversation=self.chat,
            direction="in",
            type="text",
            text="Номер " + self.phone,
        )
        client = APIClient()
        client.force_authenticate(self.employee)
        for path in [
            f"/api/v1/orders/{self.order.id}",
            f"/api/v1/contacts/{self.contact.id}",
            "/api/v1/conversations",
            f"/api/v1/conversations/{self.chat.id}/messages",
        ]:
            response = client.get(path)
            self.assertEqual(response.status_code, 200, path)
            self.assertNotIn(self.phone, str(response.data), path)
            self.assertNotIn(self.phone[1:], str(response.data), path)
        self.contact.display_name = self.phone
        self.contact.save()
        self.assertEqual(
            serialize_order(self.employee, self.order)["contact"]["display_name"], "Клиент"
        )
        self.assertEqual(
            serialize_order(self.admin, self.order)["contact"]["primary_phone"], self.phone
        )

    def test_submit_api_accepts_photo_only_and_approve_requires_amount(self):
        import uuid

        from rest_framework.test import APIClient

        client = APIClient()
        client.force_authenticate(self.employee)
        for data in [{"report_ids": ["oops"]}, {"report_ids": [999999]}]:
            response = client.post(
                f"/api/v1/orders/{self.order.id}/submit",
                data,
                format="json",
                HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
            )
            self.assertEqual(response.status_code, 422, str(response.data))
        response = client.post(
            f"/api/v1/orders/{self.order.id}/submit",
            {"report_ids": [self.report.id]},
            format="json",
            HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
        )
        self.assertEqual(response.status_code, 200, str(response.data))
        self.assertIsNone(response.data["final_amount"])
        client.force_authenticate(self.admin)
        for data in [
            {},
            {"final_amount": -1},
            {"final_amount": "oops"},
            {"final_amount": 2147483648},
        ]:
            response = client.post(
                f"/api/v1/orders/{self.order.id}/approve",
                data,
                format="json",
                HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
            )
            self.assertEqual(response.status_code, 422, str(response.data))
        response = client.post(
            f"/api/v1/orders/{self.order.id}/approve",
            {"final_amount": 12500},
            format="json",
            HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
        )
        self.assertEqual(response.status_code, 200, str(response.data))
        self.assertEqual(response.data["final_amount"], 12500)


class MissingConversationAccessTests(TestCase):
    def setUp(self):
        EmployeeAccessTests.setUp(self)

    def test_employee_can_open_and_send_to_client_chat_without_explicit_order_chat(self):
        from apps.conversations.policy import can_send

        self.chat.contact = self.contact
        self.chat.save()
        self.order.conversation_id = None
        self.order.save()
        services.take_order(actor=self.employee, order_id=self.order.id)
        self.order.refresh_from_db()
        self.assertTrue(can_send(self.employee, self.chat))
        self.assertEqual(
            serialize_order(self.employee, self.order)["conversation_id"], self.chat.id
        )
        self.assertIsNone(serialize_order(self.employee, self.order)["contact"]["primary_phone"])
        self.order.status = "review"
        self.order.save()
        self.assertFalse(can_send(self.employee, self.chat))

    def test_contact_fallback_does_not_expose_other_clients_or_other_organizations(self):
        from apps.conversations.policy import can_send

        self.chat.contact = self.contact
        self.chat.save()
        self.order.conversation_id = None
        self.order.save()
        services.take_order(actor=self.employee, order_id=self.order.id)
        stranger = Contact.objects.create(organization=self.org, display_name="Other client")
        other_chat = Conversation.objects.create(
            organization=self.org,
            instance=self.chat.instance,
            contact=stranger,
            wa_chat_id="other@c.us",
        )
        self.assertFalse(can_send(self.employee, other_chat))
        self.assertTrue(can_send(self.employee, self.chat))
