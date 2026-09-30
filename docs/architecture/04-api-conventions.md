# 04. Соглашения API

## 4.1 Общие
- Базовый путь `/api/v1/`. Ломающие изменения появляются только в `/api/v2/`. Добавление необязательного поля в ответ не считается ломающим изменением: клиенты обязаны игнорировать неизвестные поля и неизвестные значения enum.
- JSON, `snake_case`, UTF-8. Даты: ISO 8601 UTC (`2026-09-30T10:15:00Z`).
- ID в JSON — целые числа.
- Каждый ответ содержит заголовок `X-Request-ID` (берётся из запроса, если клиент прислал, иначе генерируется). Он же пишется в логи и в тело ошибки.
- Аутентификация: `Authorization: Bearer <access>`.
- Только HTTPS в prod. `SECURE_PROXY_SSL_HEADER` настроен под Caddy.

## 4.2 Формат ошибок (RFC 9457, `application/problem+json`)

```json
{
  "type": "https://docs.custom-messenger.local/errors/employee_has_active_order",
  "code": "employee_has_active_order",
  "title": "У сотрудника уже есть заказ в работе",
  "status": 409,
  "detail": "Завершите заказ #1051, прежде чем брать новый.",
  "request_id": "7f9c...",
  "errors": null,
  "meta": { "active_order_ids": [51] }
}
```

- `code` — стабильная машинная строка. Клиенты ветвятся только по `code`, никогда по `title`/`detail`.
- `errors` — только для `validation_error`: `{ "field_name": [ { "code": "required", "message": "..." } ] }`, поле `non_field_errors` для общих ошибок.
- `meta` — дополнительные данные конкретной ошибки (`current_version`, `active_order_ids`).

Реализация: `apps/core/errors.py`:
- `class DomainError(Exception): code, status, title, detail, meta`
- подклассы: `NotFound`, `Forbidden`, `Conflict`, `ValidationFailed`, `RateLimited`;
- `EXCEPTION_HANDLER = "apps.core.errors.problem_exception_handler"` переводит `DomainError`, DRF `ValidationError`/`NotAuthenticated`/`PermissionDenied`/`Throttled`/`Http404` в единый формат. Необработанное исключение → 500 `internal_error` без stack trace в теле.

Полный каталог кодов:

| code | HTTP |
|---|---|
| `validation_error` | 422 |
| `malformed_request` | 400 |
| `not_authenticated` | 401 |
| `token_invalid` | 401 |
| `invalid_credentials`, `account_not_activated` | 401 |
| `invalid_code` | 422 |
| `otp_expired` | 410 |
| `request_already_pending`, `request_not_pending`, `request_not_applicable` | 409 |
| `forbidden` / `forbidden_role` / `not_assignee` / `no_organization` | 403 |
| `not_found` | 404 |
| `invalid_transition`, `order_not_available`, `employee_has_active_order`, `assignee_busy`, `version_conflict`, `contact_phone_exists` | 409 |
| `idempotency_key_required` | 428 |
| `idempotency_in_progress` | 409 |
| `idempotency_key_reused` | 422 |
| `rate_limited` | 429 |
| `internal_error` | 500 |

Валидация отдаётся со статусом 422, а не 400: так проще отличать «сломанный JSON» (400) от «неверные данные» (422).

## 4.3 Идемпотентность

Все `POST` (кроме `/auth/*`, `/realtime/ticket`) и `PATCH` требуют заголовок `Idempotency-Key`: UUID v4, который клиент генерирует **один раз на намерение пользователя** и переиспользует при повторах этого же намерения.

Алгоритм (`apps/core/idempotency.py`, декоратор `@idempotent` над методом view):

1. Нет заголовка → `428 idempotency_key_required`.
2. `request_hash = sha256(canonical_json(body) + method + path)`.
3. В **отдельной** транзакции `INSERT ... ON CONFLICT DO NOTHING` запись `(user, key, state=in_progress)`.
4. Если запись уже была:
   - `completed` и hash совпадает → вернуть сохранённые `response_status` + `response_body` с заголовком `Idempotent-Replayed: true`;
   - `completed` и hash другой → `422 idempotency_key_reused`;
   - `in_progress` → `409 idempotency_in_progress` (клиент повторит позже).
5. Выполнить view. Сохранить ответ со статусом `2xx` или `4xx`, если это `409`/`422` доменной ошибки: повтор должен давать тот же результат. При `5xx` или необработанном исключении запись **удаляется**, чтобы можно было повторить.
6. Записи старше 24 ч удаляет beat-задача `core.purge_idempotency` (каждый час).

Запись идемпотентности живёт вне бизнес-транзакции. Иначе при откате пропадёт и она, и параллельный дубль пройдёт.

## 4.4 Пагинация

Курсорная (`rest_framework.pagination.CursorPagination` с `ordering = ("-created_at", "-id")`), `limit` по умолчанию 20, максимум 100.

```json
{ "results": [...], "next_cursor": "cD0yMDI2...", "has_more": true }
```

Запрос следующей страницы: `?cursor=<next_cursor>`. Кастомный класс `apps/core/pagination.py::CursorPage` переименовывает поля под этот формат. Offset-пагинации нет: списки меняются в реальном времени, и offset даёт дубли и пропуски.

## 4.5 Оптимистичная блокировка
Изменяемые ресурсы имеют `version`. `PATCH` требует `version` в теле. Несовпадение → `409 version_conflict` с `meta.current_version`. Переходы статусов не требуют `version`: сервер проверяет статус под блокировкой.

## 4.6 Ограничение частоты (DRF throttling, хранение в Redis)
- `/auth/login`: 10/мин на IP и 5/мин на телефон (кастомный throttle по полю `phone`).
- `/auth/otp/request`: 1 раз в 60 с и 5/час на телефон, 20/час на IP (05-auth §5.2).
- `/auth/otp/verify`: 20/мин на IP (попытки на один код ограничены отдельно, 5 штук).
- Общий лимит: 600/мин на пользователя.
- `/orders/{id}/take`: 30/мин на пользователя.
- Webhook Green API: без throttle (защита токеном), но с лимитом размера тела 1 МБ.

## 4.7 OpenAPI
- `contracts/openapi.yaml` — договор с клиентами. Изменение контракта = PR, который меняет `openapi.yaml` + код + тесты вместе.
- drf-spectacular генерирует схему из кода. Тест `tests/test_openapi_contract.py` генерирует схему и сравнивает с `contracts/openapi.yaml` по путям, методам, параметрам, схемам запросов и ответов (скрипт нормализации в `backend/scripts/openapi_diff.py`). Расхождение ломает CI.
- Порядок работы: сначала правка `openapi.yaml`, потом код, пока тест не станет зелёным.
