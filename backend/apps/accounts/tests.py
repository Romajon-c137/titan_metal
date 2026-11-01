import uuid
from django.test import TestCase, override_settings
from rest_framework.test import APIClient
from .models import User, Organization, AdministrationAudit
from .tokens import issue_tokens


@override_settings(ALLOWED_HOSTS=["testserver"], DEMO_TRUST_ALL_DEVICES=True)
class AdministrationTests(TestCase):
    def setUp(self):
        self.org = Organization.objects.create(name="Company", slug="company")
        self.admin = User.objects.create_user(
            phone="+996700000001",
            password="InitialPass!2026",
            full_name="Administrator",
            organization=self.org,
            role="admin",
        )
        self.employee = User.objects.create_user(
            phone="+996700000002",
            password="InitialPass!2026",
            full_name="Employee",
            organization=self.org,
        )
        self.client = APIClient()
        self.client.force_authenticate(self.admin)

    def post(self, path, data):
        return self.client.post(
            "/api/v1/administration/" + path,
            data,
            format="json",
            secure=True,
            HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
        )

    def patch(self, path, data):
        return self.client.patch(
            "/api/v1/administration/" + path,
            data,
            format="json",
            secure=True,
            HTTP_IDEMPOTENCY_KEY=str(uuid.uuid4()),
        )

    def test_employee_has_no_administration_access(self):
        self.client.force_authenticate(self.employee)
        for path in ["overview", "company", "team", "districts", "audit"]:
            self.assertEqual(
                self.client.get("/api/v1/administration/" + path, secure=True).status_code, 403
            )
        self.assertEqual(
            self.post(
                "team",
                {"full_name": "Other", "phone": "+996700000009", "password": "OtherPass!2026"},
            ).status_code,
            403,
        )
        self.assertEqual(self.patch("company", {"name": "Other"}).status_code, 403)

    def test_company_details_and_timezone_validation(self):
        result = self.patch(
            "company",
            {
                "name": "Glass Center",
                "phone": "0700000010",
                "email": "office@example.com",
                "address": "Osh, Lenin 10",
                "description": "Company details",
                "timezone": "Asia/Bishkek",
            },
        )
        self.assertEqual(result.status_code, 200, result.data)
        self.assertEqual(result.data["phone"], "+996700000010")
        self.assertEqual(self.patch("company", {"timezone": "Not/AZone"}).status_code, 422)
        self.org.refresh_from_db()
        self.assertEqual(self.org.name, "Glass Center")
        self.assertEqual(AdministrationAudit.objects.count(), 1)

    def test_create_employee_login_and_password_not_leaked(self):
        result = self.post(
            "team",
            {
                "full_name": "New Person",
                "phone": "0700000011",
                "password": "NewStaffPass!2026",
                "work_group": "street",
                "age": 30,
                "experience_years": 8,
                "photo": "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=",
                "position": "Installer",
                "note": "Works in Osh",
            },
        )
        self.assertEqual(result.status_code, 201, result.data)
        self.assertNotIn("password", result.data)
        self.assertNotIn("password", AdministrationAudit.objects.first().data)
        user = User.objects.get(pk=result.data["id"])
        self.assertTrue(user.check_password("NewStaffPass!2026"))
        self.assertEqual(user.position, "Installer")
        self.assertEqual(user.age, 30)
        self.assertEqual(user.experience_years, 8)
        self.assertEqual(user.work_group, "street")
        self.assertEqual(result.data["photo"], user.photo)
        self.assertNotIn("photo", AdministrationAudit.objects.first().data)
        client = APIClient()
        login = client.post(
            "/api/v1/auth/login",
            {
                "phone": "700000011",
                "password": "NewStaffPass!2026",
                "device": {"device_id": str(uuid.uuid4()), "platform": "android"},
            },
            format="json",
            secure=True,
        )
        self.assertEqual(login.status_code, 200, login.data)
        self.assertEqual(login.data["user"]["role"], "employee")

    def test_duplicate_and_missing_password_rejected(self):
        self.assertEqual(
            self.post(
                "team",
                {
                    "full_name": "Person",
                    "phone": self.employee.phone,
                    "password": "NewStaffPass!2026",
                    "work_group": "primary",
                },
            ).status_code,
            409,
        )
        self.assertEqual(
            self.post("team", {"full_name": "Person", "phone": "+996700000011"}).status_code, 422
        )

    def test_employee_group_is_required_on_creation(self):
        result = self.post(
            "team",
            {
                "full_name": "Без группы",
                "phone": "+996700000019",
                "password": "NewStaffPass!2026",
            },
        )
        self.assertEqual(result.status_code, 422, result.data)
        self.assertIn("work_group", result.data["errors"])

    def test_cross_organization_user_edit_and_revoke_rejected(self):
        org = Organization.objects.create(name="Other", slug="other")
        user = User.objects.create_user(
            phone="+996700000012", password="OtherPass!2026", organization=org
        )
        self.assertEqual(self.patch(f"team/{user.id}", {"full_name": "Hacked"}).status_code, 404)
        self.assertEqual(self.post(f"team/{user.id}/revoke", {}).status_code, 404)

    def test_cannot_disable_or_demote_self(self):
        self.assertEqual(self.patch(f"team/{self.admin.id}", {"is_active": False}).status_code, 403)
        self.assertEqual(self.patch(f"team/{self.admin.id}", {"role": "employee"}).status_code, 403)

    def test_reset_password_revokes_access_and_refresh(self):
        tokens = issue_tokens(self.employee, str(uuid.uuid4()))
        response = self.patch(f"team/{self.employee.id}", {"password": "UpdatedStaff!2026"})
        self.assertEqual(response.status_code, 200, response.data)
        client = APIClient()
        client.credentials(HTTP_AUTHORIZATION="Bearer " + tokens["access"])
        self.assertEqual(client.get("/api/v1/me", secure=True).status_code, 401)
        client.credentials()
        self.assertEqual(
            client.post(
                "/api/v1/auth/refresh", {"refresh": tokens["refresh"]}, format="json", secure=True
            ).status_code,
            401,
        )
        self.employee.refresh_from_db()
        self.assertTrue(self.employee.check_password("UpdatedStaff!2026"))

    def test_refresh_preserves_claims_and_rotates_once(self):
        from rest_framework_simplejwt.tokens import AccessToken

        self.employee.bump_token_version()
        tokens = issue_tokens(self.employee, str(uuid.uuid4()))
        client = APIClient()
        response = client.post(
            "/api/v1/auth/refresh", {"refresh": tokens["refresh"]}, format="json", secure=True
        )
        self.assertEqual(response.status_code, 200, response.data)
        access = AccessToken(response.data["access"])
        self.assertEqual(access["token_version"], self.employee.token_version)
        self.assertEqual(access["role"], "employee")
        self.assertEqual(access["org_id"], self.org.id)
        self.assertEqual(
            client.post(
                "/api/v1/auth/refresh", {"refresh": tokens["refresh"]}, format="json", secure=True
            ).status_code,
            401,
        )

    def test_disable_and_revoke_sessions(self):
        self.assertEqual(self.post(f"team/{self.employee.id}/revoke", {}).status_code, 200)
        self.employee.refresh_from_db()
        self.assertEqual(self.employee.token_version, 1)
        self.assertEqual(
            self.patch(f"team/{self.employee.id}", {"is_active": False}).status_code, 200
        )
        self.employee.refresh_from_db()
        self.assertFalse(self.employee.is_active)

    def test_district_create_edit_hide_and_duplicate(self):
        result = self.post("districts", {"name": "New district", "sort_order": 3})
        self.assertEqual(result.status_code, 201, result.data)
        self.assertEqual(self.post("districts", {"name": "new DISTRICT"}).status_code, 409)
        self.assertEqual(
            self.patch(
                f"districts/{result.data['id']}", {"name": "Renamed", "is_active": False}
            ).status_code,
            200,
        )
        self.assertEqual(self.client.get("/api/v1/districts", secure=True).data["results"], [])

    def test_busy_employee_cannot_be_disabled_or_promoted(self):
        from apps.contacts.models import Contact
        from apps.districts.models import District
        from apps.orders.models import Order

        contact = Contact.objects.create(organization=self.org, display_name="Client")
        district = District.objects.create(organization=self.org, name="District")
        Order.objects.create(
            organization=self.org,
            number=1,
            title="Work",
            district=district,
            contact=contact,
            address="Address",
            created_by=self.admin,
            assignee=self.employee,
            status="in_progress",
        )
        self.assertEqual(
            self.patch(f"team/{self.employee.id}", {"is_active": False}).status_code, 409
        )
        self.assertEqual(self.patch(f"team/{self.employee.id}", {"role": "admin"}).status_code, 409)
        self.employee.refresh_from_db()
        self.assertTrue(self.employee.is_active)
        self.assertEqual(self.employee.role, "employee")

    def test_district_edit_is_scoped_to_company(self):
        from apps.districts.models import District

        org = Organization.objects.create(name="Other", slug="other")
        district = District.objects.create(organization=org, name="Other district")
        self.assertEqual(
            self.patch(f"districts/{district.id}", {"name": "Hacked"}).status_code, 404
        )
        district.refresh_from_db()
        self.assertEqual(district.name, "Other district")
