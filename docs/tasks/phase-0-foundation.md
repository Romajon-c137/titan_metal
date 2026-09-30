# Фаза 0 — Фундамент

Цель: пустой, но правильно устроенный проект. Все следующие задачи опираются на решения этой фазы. Ошибки здесь самые дорогие.

---

## T-0.1 Репозиторий и зависимости
**Зависит от:** —
**Читать:** 01-system §1.2, §1.3; 08-infrastructure §8.2

**Сделать:**
1. Убедиться, что корень репозитория — папка проекта (`git rev-parse --show-toplevel` указывает на неё). Если нет — сообщить человеку и не продолжать (сейчас git-репозиторий случайно охватывает весь рабочий стол).
2. `.gitignore`: `.env`, `__pycache__/`, `.venv/`, `*.pyc`, `.pytest_cache/`, `.mypy_cache/`, `.ruff_cache/`, `htmlcov/`, `.coverage`, `media/`, `staticfiles/`.
3. `.gitattributes`: `* text=auto eol=lf` (работа на Windows, запуск в Linux-контейнерах: CRLF ломает shell-скрипты).
4. `backend/pyproject.toml` (uv): зависимости из §1.2, группа `dev` для тестов и линтеров. `requires-python = ">=3.13,<3.14"`.
5. Настройки `ruff` (line-length 100, правила `E,F,I,B,UP,DJ,S,BLE,T20,SIM,RUF`, в тестах разрешён `S101`), `mypy` (плагины `mypy_django_plugin.main`, `mypy_drf_plugin.main`, `disallow_untyped_defs = true` для `apps.*`, кроме `migrations` и `tests`), `pytest` (`DJANGO_SETTINGS_MODULE=config.settings.test`, `--strict-markers`, `-p no:cacheprovider` не нужен).
6. `uv lock`, `uv.lock` коммитится.
7. `.env.example` — полный список из 08-infrastructure §8.2.

**Критерии приёмки:**
- `uv sync --frozen` проходит на чистой машине.
- `.env` в `.gitignore`, `.env.example` не содержит реальных секретов.

---

## T-0.2 Каркас Django и настройки
**Зависит от:** T-0.1
**Читать:** 01-system §1.3, §1.4; 08-infrastructure §8.2

**Сделать:**
1. `backend/config/` с `settings/{base,dev,test,prod}.py`, `urls.py`, `asgi.py`, `wsgi.py`.
2. `base.py`:
   - `INSTALLED_APPS`: django.contrib.*, `rest_framework`, `rest_framework_simplejwt.token_blacklist`, `drf_spectacular`, `channels`, `django.contrib.postgres`, и приложения `apps.core`, `apps.accounts`, `apps.districts`, `apps.contacts`, `apps.orders`, `apps.realtime`, `apps.whatsapp` (пустые пока приложения создать с `apps.py`, `label` = последнее имя);
   - `DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"`, `USE_TZ = True`, `TIME_ZONE = "UTC"`, `LANGUAGE_CODE = "ru"`;
   - `AUTH_USER_MODEL = "accounts.User"` (модель создаётся в T-0.3);
   - `DATABASES` из `DATABASE_URL`, `CONN_MAX_AGE = 60`, `CONN_HEALTH_CHECKS = True`, `ATOMIC_REQUESTS = False` (транзакции явные в сервисах);
   - `REST_FRAMEWORK`: JSON renderer/parser only (+ BrowsableAPI только в dev), `DEFAULT_AUTHENTICATION_CLASSES` пока simplejwt, `DEFAULT_PERMISSION_CLASSES = [IsAuthenticated]`, `DEFAULT_SCHEMA_CLASS = drf_spectacular.openapi.AutoSchema`;
   - `SPECTACULAR_SETTINGS`: title/version как в контракте, `COMPONENT_SPLIT_REQUEST = True`, `SERVE_INCLUDE_SCHEMA = False`.
3. `prod.py`: `DEBUG=False`, `SECURE_PROXY_SSL_HEADER`, `SESSION_COOKIE_SECURE`, `CSRF_COOKIE_SECURE`, `SECURE_HSTS_SECONDS=31536000`, обязательные env без default (падение при старте).
4. `test.py`: быстрый hasher (`MD5PasswordHasher`) только для тестов, `CELERY_TASK_ALWAYS_EAGER = False` (задачи вызываются явно), in-memory channel layer.
5. **Не запускать `migrate`** до завершения T-0.3.

**Критерии приёмки:**
- `python manage.py check --deploy --settings=config.settings.prod` с тестовыми env не выдаёт предупреждений уровня ERROR.
- В репозитории нет ни одной миграции.

---

## T-0.3 Кастомный User и Organization до первой миграции
**Зависит от:** T-0.2
**Читать:** 02-domain-model (accounts), 05-auth, ADR-0004

**Сделать:**
1. `apps/core/models.py`: абстрактные `TimestampedModel`, `OrgScopedModel`.
2. `apps/accounts/enums.py`: `Role(TextChoices)`: `ADMIN="admin"`, `EMPLOYEE="employee"`.
3. `apps/accounts/models.py`: `Organization`, `User(AbstractBaseUser, PermissionsMixin)` со всеми полями из 02-domain-model, включая `token_version` и `phone_verified_at`. `create_user(phone, password=None)` без пароля вызывает `set_unusable_password()` (ADR-0013). `UserManager` с `create_user(phone, password, **extra)` и `create_superuser`. Телефон нормализуется в менеджере функцией `apps.core.phones.normalize_phone`.
4. `apps/core/phones.py`: `normalize_phone(raw: str, region="KG") -> str` (E.164), бросает `ValidationFailed(code="invalid_phone")`.
5. Constraint `user_org_required_unless_superuser`.
6. `PASSWORD_HASHERS` с Argon2 первым.
7. Первая миграция `accounts/0001_initial.py`, затем `migrate`.

**Тесты:**
- `normalize_phone`: `"+996 555 430 820"`, `"0555430820"`, `"996555430820"` → `"+996555430820"`; мусор → ошибка.
- Нельзя создать не-суперпользователя без организации (IntegrityError).

**Критерии приёмки:** `AUTH_USER_MODEL` работает, `createsuperuser` по телефону работает.

---

## T-0.4 Docker Compose и Dockerfile
**Зависит от:** T-0.3
**Читать:** 08-infrastructure §8.1, §8.4

**Сделать:**
1. `backend/Dockerfile`, multi-stage: `base` (python:3.13-slim, uv, непривилегированный пользователь `app`), `dev`, `prod` (collectstatic), `worker` (prod + ffmpeg).
2. `compose.yaml` в корне: `db`, `redis`, `minio` + `minio-init` (создание бакета), `web`, `worker`, `beat`. Healthcheck у db/redis, `depends_on: condition: service_healthy`.
3. `web` выполняет `python manage.py migrate --noinput && uvicorn config.asgi:application --host 0.0.0.0 --port 8000 --reload`.
4. Volume для кода в dev (`./backend:/app`) и для данных Postgres.
5. `backend/README.md`: как запустить, как выполнить тесты, как создать суперпользователя.

**Критерии приёмки:**
- `docker compose up -d` на чистой машине → `curl localhost:8000/admin/login/` отдаёт 200.
- `docker compose run --rm web pytest` запускается (пусть и на 0 тестах) против Postgres.

---

## T-0.5 core: ошибки, request-id, логи
**Зависит от:** T-0.4
**Читать:** 04-api-conventions §4.1, §4.2; 08-infrastructure §8.3

**Сделать:**
1. `apps/core/errors.py`: `DomainError` и подклассы (`NotFound`, `Forbidden`, `Conflict`, `ValidationFailed`, `RateLimited`) с полями `code`, `status`, `title`, `detail`, `meta`, `errors`. Каталог кодов — константы в том же модуле.
2. `problem_exception_handler`: переводит `DomainError`, DRF `ValidationError` (→ 422 `validation_error`, формат `errors` из §4.2), `ParseError` (→ 400 `malformed_request`), `NotAuthenticated`/`AuthenticationFailed` (→ 401), `PermissionDenied` (→ 403 `forbidden`), `Http404`/`DRF NotFound` (→ 404), `Throttled` (→ 429 + `Retry-After`), прочее (→ 500 `internal_error`, лог с traceback). `Content-Type: application/problem+json`.
3. `apps/core/middleware.py::RequestIdMiddleware`: `X-Request-ID` из запроса (если это валидная строка до 64 символов `[A-Za-z0-9-]`) или uuid4, contextvar, заголовок ответа.
4. JSON-логирование (`python-json-logger`) + фильтр, который добавляет `request_id`, `user_id`, `org_id` из contextvar.
5. Тестовая view в `tests/` (не в urls prod), которая бросает каждое исключение.

**Тесты:** каждое исключение → правильные `status`, `code`, `content-type`, `request_id` в теле совпадает с заголовком; 500 не раскрывает traceback.

---

## T-0.6 Пагинация и health
**Зависит от:** T-0.5
**Читать:** 04-api-conventions §4.4; контракт `/healthz`, `/readyz`

**Сделать:**
1. `apps/core/pagination.py::CursorPage` — наследник `CursorPagination`: `ordering = ("-created_at", "-id")`, `page_size = 20`, `page_size_query_param = "limit"`, `max_page_size = 100`, ответ `{results, next_cursor, has_more}`. `next_cursor` — только значение параметра `cursor`, а не полный URL. Переопределить `get_paginated_response_schema` для drf-spectacular.
2. `/healthz` → `{"status":"ok"}` без обращений к БД. `/readyz` → `SELECT 1` + Redis `PING`, при ошибке 503 problem.

**Тесты:** пагинация на 45 объектах (3 страницы, без дублей и пропусков, в том числе при вставке нового объекта между запросами страниц); `/readyz` при недоступном Redis (мок) → 503.

---

## T-0.7 Celery
**Зависит от:** T-0.4
**Читать:** 01-system §1.1, 08-infrastructure

**Сделать:**
1. `config/celery.py`, автообнаружение задач. `task_acks_late = True`, `task_reject_on_worker_lost = True`, `worker_prefetch_multiplier = 1`, `task_time_limit = 300`, `task_soft_time_limit = 240`, JSON-сериализация only.
2. Передача `request_id` в заголовках задачи (сигналы `before_task_publish` / `task_prerun`).
3. `CELERY_BEAT_SCHEDULE` в settings (пока пустой словарь + комментарий, куда добавлять).
4. Задача-пример `core.ping` для smoke-теста.

**Критерии приёмки:** в compose `worker` выполняет `core.ping` (проверить командой `celery -A config call core.ping`).

---

## T-0.8 CI и сверка OpenAPI
**Зависит от:** T-0.6
**Читать:** 08-infrastructure §8.6; 04-api-conventions §4.7; ADR-0010

**Сделать:**
1. `.github/workflows/backend.yml` по §8.6.
2. `backend/scripts/openapi_diff.py`: загружает `contracts/openapi.yaml` и схему drf-spectacular (`SchemaGenerator().get_schema(public=True)`), нормализует (разворачивает `$ref`, сортирует ключи, удаляет `description`, `examples`, `title`, `summary`, `tags`, `operationId`) и сравнивает множество путей/методов, параметры (name, in, required, тип), requestBody-схемы и схемы ответов по статус-кодам. Выводит человекочитаемый diff.
3. `tests/test_openapi_contract.py`: вызывает diff **только для путей, которые уже реализованы** (список `IMPLEMENTED_PATHS` в тесте; каждая задача, реализующая эндпоинт, добавляет его туда). Нереализованные пути контракта игнорируются, лишние пути в коде роняют тест.
4. Тест валидности контракта: `openapi-spec-validator` на `contracts/openapi.yaml`.

**Критерии приёмки:** CI зелёный на пустом проекте, контракт валиден.
