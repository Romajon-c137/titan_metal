# 02. Модель данных

Общие правила для всех моделей:
- Первичный ключ: `BigAutoField` (`DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"`).
- Все даты — `DateTimeField`, `USE_TZ = True`, хранение в UTC. В API — ISO 8601 с `Z`.
- `created_at = DateTimeField(auto_now_add=True, db_index=False)`, `updated_at = DateTimeField(auto_now=True)` — через абстрактную `apps.core.models.TimestampedModel`.
- Бизнес-модели наследуют `apps.core.models.OrgScopedModel` (абстрактная): `organization = ForeignKey(Organization, on_delete=PROTECT, related_name="+")`.
- Удаление бизнес-данных — никогда `CASCADE` от организации/пользователя. Везде `PROTECT`, кроме явно указанного.
- Строки перечислений — `TextChoices` в `enums.py`, в БД хранится английское значение (`in_progress`), подписи на русском.
- Каждый `CheckConstraint`/`UniqueConstraint` имеет явное `name`.
- Телефоны хранятся в E.164 (`+996555430820`) после нормализации `phonenumbers` с регионом по умолчанию `KG`.

---

## accounts

### Organization
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| name | varchar(120) | not null |
| slug | varchar(50) | unique |
| timezone | varchar(64) | default `Asia/Bishkek` |
| created_at | timestamptz | |

### User (кастомная модель, `AUTH_USER_MODEL = "accounts.User"`)
Создаётся **до первой миграции**. Позже поменять модель пользователя практически невозможно.

| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK Organization | null=True только для суперпользователя Django admin |
| phone | varchar(20) | unique, E.164, `USERNAME_FIELD` |
| full_name | varchar(120) | not null |
| role | varchar(16) | `admin` \| `employee` |
| is_active | bool | default true |
| is_staff | bool | доступ к Django admin |
| is_superuser | bool | из PermissionsMixin |
| password | | Argon2 (`argon2-cffi`, первым в `PASSWORD_HASHERS`); **unusable** до активации (ADR-0013) |
| phone_verified_at | timestamptz | null; ставится при первом подтверждении кодом |
| token_version | int | default 0; см. 05-auth §5.2 |
| last_seen_at | timestamptz | null |
| created_at, updated_at | | |

Constraints:
- `user_org_required_unless_superuser`: `CHECK (organization_id IS NOT NULL OR is_superuser)`.

API отвечает `403 no_organization`, если у пользователя нет организации.

### Device
Одна запись на установку приложения. Нужна для push и для отзыва сессий конкретного телефона.

| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| user | FK User | CASCADE |
| device_id | uuid | генерирует клиент один раз при установке |
| platform | varchar(16) | `ios` \| `android` \| `web` |
| app_version | varchar(32) | |
| push_token | text | null (заполняется в фазе push) |
| last_seen_at | timestamptz | |
| verified_at | timestamptz | null; устройство доверенное, пока не null (ADR-0013) |
| revoked_at | timestamptz | null; logout текущей сессии |

Constraints: `UniqueConstraint(user, device_id)`.

### OtpChallenge
Код подтверждения, отправленный в WhatsApp.

| Поле | Тип | Ограничения |
|---|---|---|
| id | uuid | PK (`uuid4`); уходит клиенту как `challenge_id` |
| user | FK User | null (для неизвестного номера запись не создаётся, см. 05-auth) |
| phone | varchar(20) | E.164 |
| purpose | varchar(16) | `activate` \| `login` \| `reset_password` |
| device_id | uuid | устройство, которое станет доверенным |
| code_hash | char(64) | `hmac_sha256(OTP_HMAC_KEY, challenge_id + code)` |
| attempts | smallint | default 0, максимум 5 |
| expires_at | timestamptz | created_at + 5 мин |
| consumed_at | timestamptz | null |
| delivery_status | varchar(12) | `queued` \| `sent` \| `failed` |
| created_at | timestamptz | |

Индексы: `(phone, created_at)` для лимитов. Хранение 30 дней.

### PasswordSetupToken
Выдаётся после проверки кода с целью `activate` или `reset_password`. Одноразовый, живёт 10 минут. Хранится в Redis (`pwd_setup:{token}` → `user_id:device_id`), в БД его нет.

---

## core

### OrganizationCounter
Монотонные счётчики в пределах организации. Выдаются только функцией `apps.core.counters.next_value(org_id, key)`, которая делает `select_for_update` и должна вызываться внутри `transaction.atomic()`.

| Поле | Тип | Ограничения |
|---|---|---|
| organization | FK | |
| key | varchar(32) | `order_number`, `event_seq` |
| value | bigint | последний выданный номер |

Constraints: `UniqueConstraint(organization, key)`. Начальное значение `order_number` — `ORDER_NUMBER_START - 1` (env, по умолчанию 1000).

Строка счётчика создаётся при создании организации (data-миграция + сигнал/сервис `create_organization`). `next_value` при отсутствии строки делает `get_or_create` и повторный `select_for_update`.

### IdempotencyRecord
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| user | FK User | CASCADE |
| key | varchar(64) | значение заголовка `Idempotency-Key` |
| method | varchar(8) | |
| path | varchar(255) | |
| request_hash | char(64) | sha256 канонического JSON тела |
| state | varchar(16) | `in_progress` \| `completed` |
| response_status | smallint | null |
| response_body | jsonb | null |
| created_at | timestamptz | |
| expires_at | timestamptz | created_at + 24 ч |

Constraints: `UniqueConstraint(user, key)`. Индекс по `expires_at` (очистка).

---

## districts

### District
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| name | varchar(80) | |
| sort_order | int | default 0 |
| is_active | bool | default true |

Constraints: `UniqueConstraint(organization, Lower(name))` — `district_name_unique_ci`.
Seed для dev: Ош, Манас, Ноокат, Пуш (из макета).

---

## contacts

### Contact
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| display_name | varchar(120) | |
| note | text | blank |
| created_by | FK User | null, SET_NULL |
| created_at, updated_at | | |

Индекс: GIN trigram на `display_name` (расширение `pg_trgm` включается миграцией `TrigramExtension()`), для поиска `?query=`.

### ContactPhone
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | денормализация для уникальности |
| contact | FK Contact | CASCADE |
| e164 | varchar(20) | |
| is_primary | bool | |
| wa_chat_id | varchar(64) | null; вид `996555430820@c.us` |

Constraints:
- `UniqueConstraint(organization, e164)` — один номер = один контакт в организации.
- `UniqueConstraint(contact) WHERE is_primary` — `one_primary_phone_per_contact`.

---

## orders

### Order
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| number | bigint | публичный номер «#1054», из `OrganizationCounter(order_number)` |
| title | varchar(120) | 3..120 символов после strip |
| description | text | 0..2000 |
| district | FK District | PROTECT |
| address | varchar(300) | 3..300 |
| contact | FK Contact | PROTECT |
| conversation | FK Conversation | null, SET_NULL |
| status | varchar(16) | `new` \| `in_progress` \| `review` \| `completed` \| `cancelled` |
| assignee | FK User | null, PROTECT |
| created_by | FK User | PROTECT |
| version | int | начинается с 1, +1 при каждом изменении |
| is_extra | bool | default false; заказ получен сверх лимита по одобренному запросу `extra_order` (ADR-0017); сбрасывается при возврате в `new` |
| total_amount | int | default 0, ≥ 0; итоговая сумма клиента, в сомах (ADR-0018) |
| advance_amount | int | default 0, ≥ 0; аванс от клиента |
| employee_amount | int | default 0, ≥ 0; сумма к выплате исполнителю |
| last_return_reason | varchar(500) | blank; денормализация для UI |
| created_at, updated_at | | |
| taken_at, submitted_at, completed_at, cancelled_at | timestamptz | null |

Constraints (все обязательны, это последний рубеж защиты инвариантов):
- `order_number_unique_per_org`: `UniqueConstraint(organization, number)`.
- `one_primary_order_per_assignee`: `UniqueConstraint(fields=[assignee], condition=Q(status="in_progress", is_extra=False))` — не больше одного **основного** заказа в работе.
- `order_new_is_not_extra`: `CHECK (status <> 'new' OR NOT is_extra)`.
- `order_amounts_non_negative`: `CHECK (total_amount >= 0 AND advance_amount >= 0 AND employee_amount >= 0)`.
- `order_new_has_no_assignee`: `CHECK (status <> 'new' OR assignee_id IS NULL)`.
- `order_active_has_assignee`: `CHECK (status NOT IN ('in_progress','review','completed') OR assignee_id IS NOT NULL)`.
- `order_status_valid`: `CHECK (status IN (...))`.

Индексы:
- `(organization, status, -created_at, -id)` — списки по вкладкам.
- `(organization, assignee, status)` — «мои заказы».
- `(organization, district, status)` — фильтр по району.

### OrderTransition
Неизменяемый журнал. Никогда не обновляется и не удаляется.

| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| order | FK Order | PROTECT |
| action | varchar(16) | `create` \| `edit` \| `take` \| `assign` \| `unassign` \| `submit` \| `approve` \| `return` \| `cancel` |
| from_status | varchar(16) | null для `create` |
| to_status | varchar(16) | |
| actor | FK User | PROTECT |
| comment | varchar(500) | blank; для `return`/`cancel` обязателен |
| changes | jsonb | для `edit`: `{"field": [old, new]}`; для `assign`/`unassign`: `{"assignee_id": [old, new]}` |
| request | FK OrderRequest | null; переход выполнен при одобрении запроса |
| created_at | timestamptz | |

Индекс: `(order, created_at)`.

### OrderRequest (раздел «Запросы», ADR-0014)
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| order | FK Order | PROTECT; для `extra_order` — запрашиваемый заказ в статусе `new`, для остальных — заказ автора |
| kind | varchar(16) | `extra_order` \| `cancel` \| `change` \| `release` |
| status | varchar(16) | `pending` \| `approved` \| `rejected` \| `withdrawn` \| `expired` |
| author | FK User | PROTECT; для `extra_order` — сотрудник с заказом в работе; для остальных — исполнитель заказа |
| comment | varchar(1000) | 3..1000; пояснение сотрудника |
| changes | jsonb | только для `change`: `{"address": {"from": "...", "to": "..."}}`; `from` фиксируется при создании |
| resolved_by | FK User | null |
| resolution_comment | varchar(500) | blank; для `rejected` обязателен |
| resolved_at | timestamptz | null |
| created_at, updated_at | | |

Constraints:
- `one_pending_request_per_kind`: `UniqueConstraint(order, kind, author) WHERE status='pending'`.
- `request_changes_only_for_change`: `CHECK ((kind = 'change') = (changes IS NOT NULL))`.
Индексы: `(organization, status, -created_at, -id)`, `(author, status)`, `(order, status)`.

---

## realtime

### Event (outbox + журнал для восстановления)
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| seq | bigint | из `OrganizationCounter(event_seq)`; это курсор клиента |
| type | varchar(48) | `order.created`, ... |
| to_all | bool | видят все сотрудники организации |
| to_admins | bool | видят администраторы |
| to_user_ids | bigint[] | default `[]`; видят конкретные пользователи (ADR-0016) |
| data | jsonb | тонкая полезная нагрузка (см. 06-realtime.md) |
| created_at | timestamptz | |

Constraints: `UniqueConstraint(organization, seq)`. Индекс: GIN по `to_user_ids`. Хранение 7 дней (Celery beat чистит).

---

## whatsapp (фаза 5)

### WhatsAppInstance
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| id_instance | varchar(32) | unique; идентификатор Green API |
| api_url | varchar(200) | например `https://7103.api.greenapi.com` |
| media_url | varchar(200) | |
| webhook_slug | uuid | unique, часть URL webhook |
| state | varchar(32) | `authorized`, `notAuthorized`, `blocked`, `unknown` |
| state_checked_at | timestamptz | null |
| is_active | bool | |

Секреты (`apiTokenInstance`, `webhookUrlToken`) **не хранятся в БД** в v1: переменные окружения `GREEN_API_TOKEN__<ID_INSTANCE>` и `GREEN_API_WEBHOOK_TOKEN__<ID_INSTANCE>` (ADR-0008).

### InboundWebhook
Сырой журнал входящих уведомлений. Сначала сохраняем, потом обрабатываем.

| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| instance | FK WhatsAppInstance | |
| type_webhook | varchar(48) | |
| dedupe_key | char(64) | sha256 (см. 07-whatsapp.md) |
| payload | jsonb | тело как есть |
| status | varchar(16) | `pending` \| `processed` \| `ignored` \| `failed` |
| attempts | smallint | |
| last_error | text | blank |
| received_at, processed_at | timestamptz | |

Constraints: `UniqueConstraint(instance, dedupe_key)`. Индекс `(status, received_at)`. Хранение 30 дней.

---

## conversations (фаза 6)

### Conversation
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| instance | FK WhatsAppInstance | |
| wa_chat_id | varchar(64) | `...@c.us` / `...@g.us` |
| kind | varchar(8) | `private` \| `group` |
| contact | FK Contact | null, SET_NULL |
| title | varchar(120) | |
| last_message_at | timestamptz | null |
| last_message_preview | varchar(200) | |
| unread_count | int | общий для всех сотрудников (один WhatsApp) |
| is_archived | bool | |
| history_synced_at | timestamptz | null |

Constraints: `UniqueConstraint(instance, wa_chat_id)`. Индекс `(organization, is_archived, -last_message_at)`.

### Message
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| organization | FK | |
| conversation | FK Conversation | PROTECT |
| direction | varchar(3) | `in` \| `out` |
| provider_message_id | varchar(64) | null (исходящее до отправки) |
| client_message_id | uuid | null; идемпотентность исходящих |
| sender_user | FK User | null; кто из сотрудников отправил |
| type | varchar(16) | `text`, `image`, `video`, `audio`, `voice`, `document`, `location`, `contact`, `reaction`, `poll`, `unsupported` |
| text | text | blank |
| quoted | FK Message | null, SET_NULL |
| payload | jsonb | тип-специфичные данные (координаты, vCard, ...) |
| status | varchar(12) | исх.: `pending` → `sending` → `sent` → `delivered` → `read`; `failed`; `unknown`. вх.: `received` |
| provider_timestamp | timestamptz | null |
| edited_at, deleted_at | timestamptz | null |
| created_at | timestamptz | |

Constraints:
- `UniqueConstraint(conversation, provider_message_id) WHERE provider_message_id IS NOT NULL`.
- `UniqueConstraint(organization, client_message_id) WHERE client_message_id IS NOT NULL`.
Индекс: `(conversation, -provider_timestamp, -id)`.

Статусы доставки только растут (`sent < delivered < read`); событие с меньшим рангом игнорируется — уведомления приходят не по порядку.

### Attachment
| Поле | Тип | Ограничения |
|---|---|---|
| id | bigint | PK |
| message | FK Message | CASCADE |
| kind | varchar(16) | |
| mime_type | varchar(100) | |
| size_bytes | bigint | null |
| file_name | varchar(255) | |
| storage_key | varchar(255) | ключ в S3, blank пока не скачано |
| provider_url | text | ссылка Green API (живёт ~15 дней) |
| duration_ms | int | null; для голосовых |
| state | varchar(16) | `pending` \| `stored` \| `failed` |

---

## Карта связей

```text
Organization ─┬─< User ─┬─< Device
              │         └─< OtpChallenge
              ├─< District
              ├─< Contact ─< ContactPhone
              ├─< Order >── District, Contact, Conversation?, User(assignee), User(created_by)
              │     ├─< OrderTransition >── OrderRequest?
              │     └─< OrderRequest >── User(author), User(resolved_by)?
              ├─< Event
              └─< WhatsAppInstance ─< InboundWebhook
                        └─< Conversation >── Contact?
                                └─< Message ─< Attachment
```
