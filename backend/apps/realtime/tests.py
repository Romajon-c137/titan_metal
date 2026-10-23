from django.test import TestCase
from rest_framework.test import APIClient

from apps.accounts.models import Organization, User

from .models import Event


class RealtimeTicketTests(TestCase):
    def setUp(self):
        organization = Organization.objects.create(name="Realtime", slug="realtime")
        self.user = User.objects.create(
            organization=organization,
            phone="+996700000077",
            role="employee",
        )

    def test_ticket_is_authenticated_short_lived_and_contains_cursor(self):
        Event.objects.create(
            organization=self.user.organization,
            seq=7,
            type="conversation.updated",
            to_all=True,
            data={"conversation_id": 1},
        )
        anonymous = APIClient()
        self.assertEqual(anonymous.post("/api/v1/realtime/ticket", secure=True).status_code, 401)

        client = APIClient()
        client.force_authenticate(self.user)
        response = client.post("/api/v1/realtime/ticket", secure=True)
        self.assertEqual(response.status_code, 200)
        self.assertEqual(response.data["expires_in"], 60)
        self.assertEqual(response.data["latest_seq"], 7)
        self.assertGreaterEqual(len(response.data["ticket"]), 32)
