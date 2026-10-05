# backend

Django 5.2 + DRF + Channels. Слои policy / selectors / services по [docs/architecture/](../docs/architecture/README.md).

## Быстрый старт

Из корня репозитория:

```bash
docker compose up --build -d
docker compose exec web python manage.py createsuperuser --username +996700000000
docker compose exec web python manage.py seed_demo
```

- API: http://localhost:8000/api/v1/
- Swagger: http://localhost:8000/api/docs/
- Django admin: http://localhost:8000/admin/

## Логины из seed_demo

| Роль | Телефон | Пароль |
|---|---|---|
| admin | `+996 700 000 001` | `admin1234` |
| сотрудник #1 | `+996 700 000 002` | `employee1` |
| сотрудник #2 | `+996 700 000 003` | `employee2` |

OTP в dev-режиме печатается в лог `web` (`OTP for +996… (login): 123456`).

## Разработка

```bash
docker compose exec web ruff check .
docker compose exec web ruff format --check .
docker compose exec web mypy apps config
docker compose exec web pytest -q
```

Все обязательные ADR — в [docs/adr/README.md](../docs/adr/README.md).
