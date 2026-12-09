from pathlib import Path
from tempfile import TemporaryDirectory
from datetime import datetime, timezone as datetime_timezone

from django.test import TestCase, override_settings
from rest_framework.test import APIClient

from apps.accounts.models import Organization, User
from apps.contacts.services import create_contact
from apps.districts.models import District
from apps.orders.enums import OrderStatus
from apps.orders.models import Order
from apps.orders.services import assign_order, create_order

from .models import Call
from .click_to_call import enqueue_callback
from .services import import_cdr_rows, normalize_client_phone


def inbound_rows(recording=""):
    base = {
        "calldate": "2026-10-05 12:59:17",
        "src": "550939366",
        "dst": "s",
        "dcontext": "sticky-inbound",
        "dstchannel": "",
        "duration": 12,
        "billsec": 0,
        "disposition": "FAILED",
        "uniqueid": "1791183556.1907",
        "linkedid": "1791183556.1907",
        "recordingfile": recording,
        "cnum": "550939366",
        "outbound_cnum": "",
        "sequence": 1,
    }
    answered = {
        **base,
        "dst": "202",
        "dstchannel": "PJSIP/202-000000a0",
        "duration": 28,
        "billsec": 19,
        "disposition": "ANSWERED",
        "uniqueid": "1791183556.1908",
        "sequence": 2,
    }
    return [base, answered]


class CallImportTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Titan", slug="titan-calls")
        self.admin = User.objects.create_user(
            "+996700000001", organization=self.org, role="admin"
        )
        self.employee = User.objects.create_user(
            "+996700000002", organization=self.org, role="employee", pbx_extension="202"
        )
        self.other = User.objects.create_user(
            "+996700000003", organization=self.org, role="employee", pbx_extension="203"
        )

    def test_phone_normalization(self):
        self.assertEqual(normalize_client_phone("0550 939 366"), "996550939366")
        self.assertEqual(normalize_client_phone("550939366"), "996550939366")
        self.assertEqual(normalize_client_phone("+996550939366"), "996550939366")

    def test_pbx_local_time_is_stored_as_utc_instant(self):
        import_cdr_rows(organization=self.org, rows=inbound_rows())
        self.assertEqual(
            Call.objects.get().started_at,
            datetime(2026, 10, 5, 6, 59, 17, tzinfo=datetime_timezone.utc),
        )

    @override_settings(PBX_IMPORT_TOKEN="route-secret")
    def test_internal_routes_follow_only_active_orders_with_sip(self):
        contact = create_contact(
            actor=self.admin, display_name="Клиент", phone="+996550939366"
        )
        district = District.objects.create(organization=self.org, name="Центр")
        order = Order.objects.create(
            organization=self.org,
            number=1,
            title="Монтаж",
            district=district,
            contact=contact,
            created_by=self.admin,
            status=OrderStatus.IN_PROGRESS,
            assignee=self.employee,
        )
        client = APIClient()
        url = f"/internal/pbx/routes?organization_slug={self.org.slug}"
        self.assertEqual(client.get(url, HTTP_X_FORWARDED_PROTO="https").status_code, 403)
        response = client.get(
            url,
            HTTP_X_PBX_IMPORT_TOKEN="route-secret",
            HTTP_X_FORWARDED_PROTO="https",
        )
        self.assertEqual(
            response.json(),
            {"routes": [{"phone": "996550939366", "extension": "202"}]},
        )

        order.status = OrderStatus.REVIEW
        order.save(update_fields=["status"])
        response = client.get(
            url,
            HTTP_X_PBX_IMPORT_TOKEN="route-secret",
            HTTP_X_FORWARDED_PROTO="https",
        )
        self.assertEqual(response.json(), {"routes": []})

    @override_settings(PBX_IMPORT_TOKEN="route-secret")
    def test_multiple_active_orders_for_client_and_employee(self):
        contact = create_contact(
            actor=self.admin, display_name="Клиент", phone="+996550939366"
        )
        district = District.objects.create(organization=self.org, name="Центр")
        for employee in (self.employee, self.employee, self.other):
            order = create_order(
                actor=self.admin,
                title="Монтаж",
                district_id=district.id,
                contact_id=contact.id,
                address="Адрес",
            )
            order = assign_order(actor=self.admin, order_id=order.id, assignee_id=employee.id)

        active = Order.objects.filter(contact=contact, status=OrderStatus.IN_PROGRESS)
        self.assertEqual(active.count(), 3)
        self.assertEqual(active.filter(assignee=self.employee).count(), 2)

        client = APIClient()
        url = f"/internal/pbx/routes?organization_slug={self.org.slug}"
        headers = {"HTTP_X_PBX_IMPORT_TOKEN": "route-secret", "HTTP_X_FORWARDED_PROTO": "https"}
        self.assertEqual(
            client.get(url, **headers).json(),
            {"routes": [{"phone": "996550939366", "extension": "203"}]},
        )
        order.status = OrderStatus.REVIEW
        order.save(update_fields=["status"])
        self.assertEqual(
            client.get(url, **headers).json(),
            {"routes": [{"phone": "996550939366", "extension": "202"}]},
        )

    def test_callback_is_published_atomically_on_outgoing_filesystem(self):
        with TemporaryDirectory() as directory:
            root = Path(directory)
            temporary = root / "temporary"
            outgoing = root / "outgoing"
            temporary.mkdir()
            outgoing.mkdir()
            with override_settings(
                PBX_TMP_SPOOL=temporary, PBX_OUTGOING_SPOOL=outgoing
            ):
                call_id = enqueue_callback(extension="202", phone="+996550939366")

            call_file = outgoing / f"crm-{call_id}.call"
            self.assertTrue(call_file.exists())
            self.assertIn("Channel: PJSIP/202", call_file.read_text())
            self.assertIn("Extension: 996550939366", call_file.read_text())
            self.assertEqual(list(temporary.iterdir()), [])
            self.assertEqual(list(outgoing.glob("*.tmp")), [])

    def test_linked_rows_become_one_call_and_resync_is_idempotent(self):
        contact = create_contact(
            actor=self.admin, display_name="Клиент", phone="+996550939366"
        )
        self.assertEqual(import_cdr_rows(organization=self.org, rows=inbound_rows()), 1)
        self.assertEqual(import_cdr_rows(organization=self.org, rows=inbound_rows()), 1)
        self.assertEqual(Call.objects.count(), 1)
        call = Call.objects.get()
        self.assertEqual(call.direction, "incoming")
        self.assertEqual(call.status, "answered")
        self.assertEqual(call.billsec, 19)
        self.assertEqual(call.employee, self.employee)
        self.assertEqual(call.contact, contact)

    def test_only_administrator_can_open_calls(self):
        import_cdr_rows(organization=self.org, rows=inbound_rows())
        client = APIClient()
        client.force_authenticate(self.employee)
        self.assertEqual(client.get("/api/v1/calls").status_code, 403)
        client.force_authenticate(self.admin)
        self.assertEqual(
            client.get("/api/v1/calls").json()["results"][0]["employee_extension"],
            "202",
        )

    def test_recording_supports_range_and_denies_other_employee(self):
        with TemporaryDirectory() as directory:
            relative = Path("2026/10/05/test.wav")
            path = Path(directory, relative)
            path.parent.mkdir(parents=True)
            path.write_bytes(b"0123456789")
            with override_settings(PBX_RECORDINGS_ROOT=directory):
                import_cdr_rows(
                    organization=self.org, rows=inbound_rows(recording="test.wav")
                )
                call = Call.objects.get()
                client = APIClient()
                client.force_authenticate(self.admin)
                ticket = client.post(
                    f"/api/v1/calls/{call.id}/recording-ticket"
                ).json()["url"]
                token = ticket.split("token=", 1)[1]
                response = client.get(
                    f"/api/v1/calls/{call.id}/recording?token={token}", HTTP_RANGE="bytes=2-5"
                )
                self.assertEqual(response.status_code, 206)
                self.assertEqual(b"".join(response.streaming_content), b"2345")
                self.assertEqual(response["Content-Range"], "bytes 2-5/10")
                client.force_authenticate(self.employee)
                self.assertEqual(
                    client.post(f"/api/v1/calls/{call.id}/recording-ticket").status_code, 403
                )

    def test_missed_call_does_not_offer_recording(self):
        rows = inbound_rows(recording="test.wav")[:1]
        import_cdr_rows(organization=self.org, rows=rows)
        client = APIClient()
        client.force_authenticate(self.admin)
        call = Call.objects.get()
        self.assertFalse(client.get("/api/v1/calls").json()["results"][0]["recording_available"])
        self.assertEqual(
            client.post(f"/api/v1/calls/{call.id}/recording-ticket").status_code,
            404,
        )
