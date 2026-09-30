# 08. Инфраструктура, окружения, деплой

## 8.1 Локальная разработка (`compose.yaml` в корне)

| Сервис | Образ / команда | Порт |
|---|---|---|
| `db` | `postgres:17` + volume, healthcheck `pg_isready` | 5432 |
| `redis` | `redis:7-alpine`, healthcheck | 6379 |
| `minio` | `minio/minio` + автоматическое создание бакета `media` (одноразовый `mc`) | 9000 / 9001 |
| `web` | `backend/Dockerfile`, `uvicorn config.asgi:application --reload` | 8000 |
| `worker` | `celery -A config worker -l info` | — |
| `beat` | `celery -A config beat -l info` | — |

Требования:
- `docker compose up` на чистой машине поднимает всё. `web` при старте выполняет `migrate`.
- `make`-аналог для Windows не нужен: команды описаны в `backend/README.md` (`docker compose run --rm web pytest` и т.д.).
- Тесты идут **только на PostgreSQL**, SQLite запрещён: partial unique index, `select_for_update` и `pg_trgm` на SQLite ведут себя иначе или не работают.

## 8.2 Настройки
- `config/settings/base.py` — всё общее; `dev.py`, `test.py`, `prod.py` импортируют base и переопределяют.
- Все значения из env через `django-environ`. Полный список с безопасными значениями — в `.env.example`. Реальный `.env` в git не попадает (`.gitignore`).
- `prod.py` падает при старте, если не заданы обязательные секреты: `SECRET_KEY`, `JWT_SIGNING_KEY`, `OTP_HMAC_KEY`, `OTP_DELIVERY_BACKEND=green_api` (+ токен инстанса), `DATABASE_URL`, `REDIS_URL`, `ALLOWED_HOSTS`, `CSRF_TRUSTED_ORIGINS`, S3-переменные.

Переменные окружения:

```text
DJANGO_SETTINGS_MODULE=config.settings.dev
SECRET_KEY=
JWT_SIGNING_KEY=
DEBUG=false
ALLOWED_HOSTS=
CSRF_TRUSTED_ORIGINS=
DATABASE_URL=postgres://crm:crm@db:5432/crm
REDIS_URL=redis://redis:6379/0
CELERY_BROKER_URL=redis://redis:6379/1
CHANNEL_LAYER_URL=redis://redis:6379/2
S3_ENDPOINT_URL=http://minio:9000
S3_BUCKET=media
S3_ACCESS_KEY=
S3_SECRET_KEY=
S3_REGION=us-east-1
ORDER_NUMBER_START=1000
OTP_DELIVERY_BACKEND=console
OTP_HMAC_KEY=
GREEN_API_OTP_INSTANCE=            # id_instance для отправки кодов входа
DJANGO_ADMIN_PATH=admin/
PUBLIC_BASE_URL=http://localhost:8000
SENTRY_DSN=
LOG_LEVEL=INFO
GREEN_API_TOKEN__<ID_INSTANCE>=
GREEN_API_WEBHOOK_TOKEN__<ID_INSTANCE>=
```

## 8.3 Логи и наблюдаемость
- JSON-логи в stdout (`python-json-logger`): `timestamp, level, logger, message, request_id, user_id, org_id, path, status, duration_ms`.
- Middleware `RequestIdMiddleware` пишет `request_id` в contextvar, логгер берёт его оттуда. Celery-задачи получают `request_id` через headers задачи.
- Запрещено логировать: пароли, JWT, токены Green API, тела webhook целиком на уровне INFO, телефоны клиентов на уровне INFO и выше.
- Sentry подключается, если задан `SENTRY_DSN` (`send_default_pii=False`).
- `GET /healthz` (жив ли процесс, без БД) и `GET /readyz` (проверка БД + Redis) без аутентификации.

## 8.4 Production

Сервер: одна VPS (2 vCPU / 4 ГБ достаточно на старте), Ubuntu LTS, Docker + compose plugin.

`deploy/compose.prod.yaml`:
- `caddy` — TLS от Let's Encrypt, проксирует `/api`, `/ws`, `/admin`, `/static` на `web`. `Caddyfile` в `deploy/`.
- `web` — `gunicorn config.asgi:application -k uvicorn_worker.UvicornWorker -w 3 --timeout 60`.
- `worker`, `beat` — из того же образа.
- `db` — PostgreSQL 17, volume. Порт наружу **не открывается**.
- `redis` — с `appendonly yes`, наружу не открывается.
- Медиа — внешнее S3-совместимое хранилище (или MinIO на том же сервере на первом этапе).
- Статика: `collectstatic` при сборке образа, раздача через `whitenoise`.

Образ: multi-stage `backend/Dockerfile` на `python:3.13-slim`, зависимости через `uv sync --frozen`, непривилегированный пользователь, FFmpeg только в целевом стейдже `worker`.

Деплой (`deploy/scripts/deploy.sh`, запускается на сервере):
```text
git pull --ff-only
docker compose -f deploy/compose.prod.yaml build
docker compose -f deploy/compose.prod.yaml run --rm web python manage.py migrate --noinput
docker compose -f deploy/compose.prod.yaml up -d
curl -fsS https://<домен>/readyz
```

Правила миграций для деплоя без простоя:
- Миграция должна быть совместима с предыдущей версией кода: сначала добавить колонку nullable, потом код, потом NOT NULL отдельным релизом.
- Нельзя переименовывать или удалять колонки в одном релизе с кодом, который перестал их использовать.

Доступ по SSH: вход только по ключу, отдельный пользователь `deploy` в группе `docker`, root-вход и вход по паролю отключены, `ufw` открывает 22/80/443. Секреты (`.env`) владелец кладёт на сервер сам, в git их нет.

## 8.5 Бэкапы
- `deploy/scripts/backup.sh` через cron в 03:00: `pg_dump -Fc` → сжатие → загрузка в S3 (отдельный бакет `backups`), хранение 14 дневных и 8 недельных копий.
- `restore.sh` + инструкция в `deploy/README.md`. Восстановление проверяется на staging раз в месяц.

## 8.6 CI (GitHub Actions, `.github/workflows/backend.yml`)
Сервисы postgres:17 и redis:7. Шаги:
1. `uv sync --frozen`
2. `ruff check` + `ruff format --check`
3. `mypy apps config`
4. `python manage.py makemigrations --check --dry-run` (забытые миграции)
5. `pytest -q --cov=apps --cov-fail-under=85`
6. Сверка OpenAPI (`tests/test_openapi_contract.py` входит в pytest)
