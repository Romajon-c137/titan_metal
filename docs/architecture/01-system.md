# 01. Система, стек, структура, слои

## 1.1 Контекст

```text
 Flutter (iOS/Android)      Next.js (позже)
        │  HTTPS REST + WSS           │
        └──────────────┬──────────────┘
                       ▼
                 Caddy (TLS, reverse proxy)
                       │
          ┌────────────┴─────────────┐
          ▼                          ▼
   web: Django ASGI            (тот же процесс)
   REST /api/v1/*              WebSocket /ws/v1/events
          │
          ├── PostgreSQL 17 ── источник истины
          ├── Redis 7 ──────── channel layer, брокер Celery, WS-тикеты, rate limit
          ├── worker: Celery ─ обработка webhook, отправка в Green API, медиа, очистка
          ├── beat: Celery ─── периодические задачи
          └── S3 / MinIO ───── медиа (фото, документы, голосовые)

 Green API ──webhook──► POST /api/v1/integrations/green-api/{slug}/webhook
 Green API ◄──HTTPS──── worker (только backend знает токен)
```

Жёсткие правила:
- Клиенты никогда не ходят в Green API и не знают его токен.
- Вся бизнес-логика и все проверки прав — на сервере. Клиент показывает `allowed_actions`, которые вычисляет сервер.
- Внешние вызовы (Green API, S3) никогда не выполняются внутри транзакции БД и внутри HTTP-запроса пользователя — только в Celery.

## 1.2 Стек и версии

| Компонент | Версия | Зачем |
|---|---|---|
| Python | 3.13 | |
| Django | 5.2 LTS | поддержка до 2028 |
| Django REST Framework | 3.16.x | REST |
| drf-spectacular | 0.28.x | генерация OpenAPI из кода, сверка с контрактом |
| djangorestframework-simplejwt | 5.5.x | JWT, ротация, blacklist |
| channels + channels-redis | 4.x | WebSocket |
| uvicorn + gunicorn (`uvicorn-worker`) | актуальные | ASGI-сервер |
| celery | 5.5.x | фоновые задачи |
| psycopg | 3.x (`psycopg[binary]`) | драйвер PostgreSQL |
| django-environ | актуальная | настройки из env |
| phonenumbers | актуальная | нормализация телефонов в E.164 |
| httpx | актуальная | HTTP-клиент для Green API (таймауты обязательны) |
| boto3 / django-storages | актуальные | S3 |
| pytest, pytest-django, factory-boy, freezegun, respx | — | тесты |
| ruff, mypy + django-stubs + djangorestframework-stubs | — | линт и типы |
| uv | — | менеджер зависимостей, `uv.lock` коммитится |

Точные патч-версии фиксируются в `uv.lock` в задаче T-0.1. Обновление мажорных версий — только через ADR.

## 1.3 Структура репозитория

Корень репозитория — папка `custom-messenger-claude-handoff/` (в ней будет свой `git init`).

```text
/
├── CLAUDE.md                  правила для исполнителя
├── compose.yaml               локальное окружение (postgres, redis, minio, web, worker, beat)
├── .env.example               все переменные окружения с безопасными значениями
├── contracts/
│   └── openapi.yaml           API-контракт (source of truth для клиентов)
├── backend/
│   ├── pyproject.toml
│   ├── uv.lock
│   ├── Dockerfile
│   ├── manage.py
│   ├── config/
│   │   ├── settings/
│   │   │   ├── base.py
│   │   │   ├── dev.py
│   │   │   ├── test.py
│   │   │   └── prod.py
│   │   ├── urls.py            /api/v1/, /healthz, /readyz, /admin/
│   │   ├── asgi.py            HTTP + WebSocket routing
│   │   ├── wsgi.py
│   │   └── celery.py
│   └── apps/
│       ├── core/              базовые модели, ошибки, идемпотентность, пагинация, счётчики, health
│       ├── accounts/          Organization, User, Device, auth API
│       ├── districts/         District
│       ├── contacts/          Contact, ContactPhone
│       ├── orders/            Order, OrderTransition, OrderRequest («Запросы»), policy, services, API
│       ├── realtime/          Event (outbox), WS consumer, тикеты, /events
│       ├── whatsapp/          GreenApiClient (с фазы 1: отправка кодов входа), WhatsAppInstance, InboundWebhook, задачи
│       └── conversations/     Conversation, Message, Attachment
├── deploy/
│   ├── compose.prod.yaml
│   ├── Caddyfile
│   └── scripts/               deploy.sh, backup.sh, restore.sh
├── docs/                      эта документация
├── mockup/                    макет (не трогать)
└── references/                исходные решения (не трогать)
```

Каталог `mobile/` (Flutter) ведёт другой исполнитель. Backend-исполнитель его не трогает.

> Важно: Django-приложение **нельзя** называть `channels` (как в `references/product-architecture.md`) — это имя занимает библиотека Django Channels. Интеграция называется `whatsapp`. См. ADR-0002.

## 1.4 Слои кода внутри приложения

Каждое приложение в `apps/` устроено одинаково:

```text
apps/orders/
├── models.py         только поля, Meta, constraints, индексы, __str__. Никакой бизнес-логики.
├── enums.py          TextChoices: статусы, действия
├── policy.py         чистые функции прав: can_view, can_take, allowed_actions(user, order)
├── selectors.py      чтение: queryset'ы, всегда отфильтрованные по организации и правам
├── services.py       запись: create_order, take_order ... — транзакции, блокировки, события
├── serializers.py    только преобразование данных, без запросов в БД сверх select_related
├── views.py          тонкие: разбор запроса → selector/service → serializer → ответ
├── urls.py
├── admin.py
├── tasks.py          Celery-задачи (если есть)
└── tests/
    ├── factories.py
    ├── test_policy.py
    ├── test_services.py
    └── test_api.py
```

Правила слоёв (нарушение = задача не принята):
1. View не содержит `if user.role == ...` — только вызов `policy`/`selectors`/`services`.
2. Любая запись в БД идёт через `services.py`. Serializer не вызывает `.save()` на модели для бизнес-сущностей.
3. Сервис принимает явные аргументы (`actor: User`, `order_id: int`, ...), а не `request`.
4. Сервис бросает исключения из `apps/core/errors.py` (`DomainError` с `code`), а не DRF-исключения. Перевод в HTTP-ответ — в едином обработчике.
5. Любой queryset для API начинается с `selectors.*` который фильтрует по `organization_id` пользователя. Прямой `Order.objects.all()` во view запрещён.
6. События realtime создаются только сервисами через `apps.realtime.services.emit(...)` внутри той же транзакции.
7. Внешние HTTP-вызовы — только в `tasks.py` / `clients.py`, никогда в сервисе внутри `transaction.atomic()`.

## 1.5 Порядок блокировок (защита от deadlock)

Если в одной транзакции блокируется несколько строк, порядок всегда такой:

1. `Order` (select_for_update)
2. `OrderRequest` (select_for_update)
3. `User` — если пользователей несколько, строго по возрастанию `id` (helper `_lock_users(ids)`)
4. `OrganizationCounter` (номер заказа / seq событий) — всегда последним

Счётчик событий блокируется последним и живёт до commit, поэтому порядок commit = порядок `seq`. Не добавляйте блокировок в другом порядке без ADR.

## 1.6 Многоарендность

Сейчас одна организация, но каждая бизнес-таблица содержит `organization_id` с первого дня, а каждый selector фильтрует по нему. Это стоит почти ничего сейчас и исключает болезненную миграцию потом. Пользователь принадлежит ровно одной организации (ADR-0004).
