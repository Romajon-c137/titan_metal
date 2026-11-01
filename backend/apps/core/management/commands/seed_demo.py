"""
seed_demo — тот же набор, что показывает Flutter fake-backend.
Запуск: `python manage.py seed_demo`. Идемпотентна.
"""
from __future__ import annotations

from django.core.management.base import BaseCommand, CommandError
from django.conf import settings
from django.db import transaction

from apps.accounts.enums import Role
from apps.accounts.models import Organization, User
from apps.accounts.services import create_organization
from apps.contacts.services import create_contact
from apps.districts.models import District
from apps.orders.services import create_order


class Command(BaseCommand):
    help = "Создаёт demo-организацию, сотрудников, районы, контакты и три показательных заказа."

    def handle(self, *args, **opts):
        if not settings.DEBUG:
            raise CommandError("Demo data is disabled outside local development")
        with transaction.atomic():
            org = Organization.objects.filter(slug="demo").first()
            if org is None:
                org = create_organization("Custom Messenger Demo", slug="demo")
            admin, _ = User.objects.get_or_create(
                phone="+996700000001",
                defaults={"full_name": "Айнура Рахимова", "organization": org, "role": Role.ADMIN, "is_staff": True},
            )
            if not admin.password or not admin.has_usable_password():
                admin.set_password("admin1234")
                admin.save(update_fields=["password"])
            emp1, _ = User.objects.get_or_create(
                phone="+996700000002",
                defaults={"full_name": "Мирлан Асанов", "organization": org, "role": Role.EMPLOYEE},
            )
            if not emp1.password or not emp1.has_usable_password():
                emp1.set_password("employee1")
                emp1.save(update_fields=["password"])
            emp2, _ = User.objects.get_or_create(
                phone="+996700000003",
                defaults={"full_name": "Азамат Токтоев", "organization": org, "role": Role.EMPLOYEE},
            )
            if not emp2.password or not emp2.has_usable_password():
                emp2.set_password("employee2")
                emp2.save(update_fields=["password"])

            for i, name in enumerate(["Ош", "Манас", "Ноокат", "Пуш"], start=1):
                District.objects.get_or_create(
                    organization=org, name=name, defaults={"sort_order": i, "is_active": True}
                )

            contacts = []
            for name, phone in [
                ("Алексей Миронов", "+996555430820"),
                ("Алина Ким", "+996700120884"),
                ("Мария Ли", "+996777230144"),
            ]:
                try:
                    c = create_contact(actor=admin, display_name=name, phone=phone)
                except Exception:  # уже существует
                    from apps.contacts.models import Contact

                    c = Contact.objects.get(organization=org, display_name=name)
                contacts.append(c)

            districts = list(District.objects.filter(organization=org).order_by("sort_order", "id"))
            if districts and contacts:
                seed_orders = [
                    dict(title="Ремонт кондиционера", description="Не работает охлаждение, проверить фреон.",
                         district_id=districts[0].id, address="мкр. Тунгуч, 42, кв. 14", contact_id=contacts[0].id,
                         total_amount=4500, advance_amount=1000, employee_amount=2500),
                    dict(title="Установка водонагревателя", description="Купили Ariston 80 л, нужен монтаж.",
                         district_id=districts[1 % len(districts)].id, address="ул. Айни, 7", contact_id=contacts[1].id,
                         total_amount=6000, advance_amount=2000, employee_amount=3500),
                    dict(title="Диагностика стиральной машины", description="Не отжимает.",
                         district_id=districts[2 % len(districts)].id, address="ул. Гагарина, 118", contact_id=contacts[2].id,
                         total_amount=1500, advance_amount=0, employee_amount=900),
                ]
                from apps.orders.models import Order

                if not Order.objects.filter(organization=org).exists():
                    for s in seed_orders:
                        create_order(actor=admin, **s)

        self.stdout.write(self.style.SUCCESS("seed_demo: готово"))
        self.stdout.write("admin  · +996 700 000 001 / admin1234")
        self.stdout.write("emp #1 · +996 700 000 002 / employee1")
        self.stdout.write("emp #2 · +996 700 000 003 / employee2")
