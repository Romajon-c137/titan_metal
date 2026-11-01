# TODO по полному ручному ревью — 2026-10-30

Проверено текущее рабочее дерево, включая незакоммиченные изменения. Backend запускался на
изолированной PostgreSQL с актуальными миграциями и текущим кодом. Операции выполнялись
реальными HTTP-запросами, не через unit/integration tests. Боевой экземпляр на `:8010`
использовался только для безопасных health-check из-за наличия реальных данных.

## P0 — блокирует выпуск

- [x] Flutter-приложение подключено к реальному backend.
  - Экраны работают через общий `Backend` и `HttpBackend`; production fake удалён.
  - Добавлены восстановление сессии, single-flight кэш, адресная инвалидация и WebSocket realtime.
  - `API_BASE_URL` задаётся через `--dart-define`; fake остаётся только в тестах.

- [x] Прямое завершение администратором из `in_progress` подтверждено как штатная логика.
  - Администратор должен иметь возможность закрыть заказ при отсутствии исполнителя или если
    исполнитель забыл отправить отчёт. Запрет из первоначального ревью был ложным замечанием.
  - Реализация и тест уже поддерживают `in_progress|review → completed`; OpenAPI и архитектурная
    документация синхронизированы с фактическим бизнес-правилом.

- [x] Исправить загрузку вложений в чистом production-развёртывании.
  - Production image работает как UID `10001` (`backend/Dockerfile:30`), но не создаёт/chown'ит
    `/app/media`. Новый Docker volume принадлежит root.
  - Воспроизведение на чистом volume: `POST /api/v1/orders/{id}/attachments` с PNG -> `500`;
    причина `PermissionError: [Errno 13] Permission denied: '/app/media/orders'`.
  - Docker image теперь создаёт `/app/media` и `/app/staticfiles` с владельцем `app:app`;
    локальный compose использует отдельный `media_data` volume для web и worker.

- [x] Восстановить запускаемую конфигурацию проекта.
  - Восстановлен валидный `compose.yaml` для PostgreSQL, Redis, web, worker и beat.
  - `docker compose config --quiet` проходит.

## P1 — критические функции не работают

- [x] Исправить `GET /api/v1/orders/{id}/transitions`.
  - Любой заказ с переходами возвращает `500 internal_error`.
  - Причина: `backend/apps/orders/serializers.py:254` задаёт
    `UserBriefSerializer(source="actor")`; DRF запрещает redundant source, равный имени поля.
  - Redundant `source="actor"` удалён; endpoint проверен на PostgreSQL.

- [x] Исправить `seed_demo` и документацию с demo-логинами.
  - Команда создаёт admin с `+996990373761`, но печатает и README обещает
    `+996700000001`.
  - Новые User имеют `password == ""`; `has_usable_password()` для пустой строки возвращает true,
    поэтому строки 31/38/45 не вызывают `set_password`. Все напечатанные логины дают `401`.
  - Номер admin согласован, пустой password исправляется, повторный seed идемпотентен.
  - Двойной запуск и вход всеми тремя напечатанными логинами проверены на PostgreSQL.

- [x] Реализовать отсутствующие production-функции мобильного приложения.
  - В router нет экранов администрирования, журнала звонков, создания/редактирования контакта,
    фотоотчёта/вложений и отчёта о завершении.
  - Экраны администрации, звонков, контактов, вложений и фотоотчёта восстановлены и используют
    `HttpBackend`.

- [x] Сделать постановку WhatsApp-задачи устойчивой к недоступности broker.
  - При недоступном Celery broker `POST /conversations/{id}/messages` сначала фиксирует Message в
    БД, затем callback `.delay()` падает, а клиент получает `500`.
  - Ручная проверка: после `500` исходящее сообщение уже присутствовало со статусом `pending`.
  - Ошибка публикации больше не превращает уже сохранённое сообщение в HTTP 500.
  - Добавлен `whatsapp.recover_outbound` раз в минуту для повторной постановки stale pending.

## P2 — нарушение API-контракта и неполные сценарии

- [x] Добавить idempotency ко всем изменяющим administration/chat endpoints.
  - Контракт требует `Idempotency-Key` для всех POST/PATCH, кроме auth и realtime.
  - Без ключа сейчас успешно выполняются (`200/204`):
    - `PATCH /api/v1/administration/company`;
    - `PATCH /api/v1/administration/team/{id}`;
    - `POST /api/v1/administration/team/{id}/revoke`;
    - `PATCH /api/v1/administration/districts/{id}`;
    - `POST /api/v1/conversations/{id}/read`;
    - `POST /api/v1/conversations/{id}/call-target`.
  - Company/team/revoke/district patch, mark-read и call-target теперь требуют UUID ключ.

- [ ] Не показывать сотруднику неработающую карточку «Запросы» на главной.
  - `mobile/lib/features/home/home_screen.dart:54-63` показывает и открывает `/requests` всем ролям,
    но router немедленно перенаправляет employee обратно на `/`.
  - В результате нажатие визуально ничего не делает. Карточку нужно скрыть для employee либо
    вести на его заявки, если такой продуктовый сценарий нужен.

- [ ] Реализовать реальный pull-to-refresh на главной.
  - `mobile/lib/features/home/home_screen.dart:24`: `onRefresh: () async {}`; жест завершается без
    обновления данных.

- [ ] Не скрывать ошибки загрузки экранов за пустыми/нулевыми значениями.
  - Многие `FutureBuilder` используют только `snap.data` и не отображают `hasError`, например
    главная показывает нулевые счётчики при ошибке backend. После HTTP-подключения это будет
    выглядеть как корректные пустые данные.

- [ ] Устранить расхождение README с текущим продуктом.
  - Корневой README описывает только HTML-макет и «пакет для Claude», а не фактические Django и
    Flutter приложения, их актуальный запуск, окружения и ограничения.

## Ручная матрица операций

### Подтверждено как работающее

- health/readiness: `/healthz`, `/readyz`;
- auth: login (после ручного исправления seed-паролей), OTP request/verify, reset password,
  password set, refresh с ротацией, запрет повторного refresh, logout;
- права ролей: employee получает 403 для contacts/employees/calls/administration;
- справочники и администрация: me, districts, employees, overview, company get/patch, team
  list/get/create/update/revoke, districts create/update, audit;
- контакты: list/create/get/update, нормализация KG-телефона, конфликт дубликата;
- заказы: list/detail/counts, limited/full visibility, create/edit, optimistic version conflict,
  take, ограничение одного активного заказа, assign/unassign, cancel, return completed;
- заявки: list/detail/counts, create change/cancel/release, withdraw, approve change/release,
  reject и обязательная причина;
- чаты без внешней доставки: list, messages list, location empty state, call-target, contact from
  chat, mark read, empty-message validation, ensure order conversation;
- звонки: пустой list и role restriction;
- realtime: выдача ticket и latest sequence;
- инфраструктура Django: `manage.py check` и `makemigrations --check --dry-run` проходят.

### Повторно проверено после исправлений — 2026-11-01

- Django system check и компиляция всех Python-модулей проходят;
- заказы, история переходов и recovery очереди: 23/23 сценария на PostgreSQL;
- accounts/administration/conversations: 53/53 сценария на PostgreSQL;
- `seed_demo` дважды выполняется без ошибки, вход тремя опубликованными логинами проходит;
- падение broker не превращает сохранённое сообщение в HTTP 500, stale pending подхватывает beat;
- внешний delivery WhatsApp, PBX и собранный Flutter по-прежнему требуют отдельного стенда.

### Требует отдельного стенда с внешними системами

- Green API/Wazzup webhook, доставка и статусы сообщений, медиа provider;
- Asterisk click-to-call, CDR import, recording/range streaming;
- настоящий WebSocket-сеанс через reverse proxy и reconnect/cursor recovery;
- push/background-поведение Android/iOS.

Эти пункты нельзя считать проверенными только по локальным заглушкам: нужны тестовые аккаунты
провайдеров, PBX и собранный мобильный клиент.
