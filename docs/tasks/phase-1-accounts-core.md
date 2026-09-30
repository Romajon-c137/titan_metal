# Фаза 1 — Пользователи, вход, справочники, общие механизмы

---

## T-1.1 Счётчики организации
**Зависит от:** T-0.3
**Читать:** 02-domain-model (OrganizationCounter), 01-system §1.5

**Сделать:**
1. Модель `OrganizationCounter` в `apps/core`.
2. `apps/core/counters.py::next_value(organization_id: int, key: CounterKey) -> int`:
   - вне `connection.in_atomic_block` → `RuntimeError`;
   - `select_for_update().get(...)`; если строки нет — `get_or_create` с начальным значением (`order_number`: `settings.ORDER_NUMBER_START - 1`, `event_seq`: 0) и повторный `select_for_update`;
   - `value += 1`, `save(update_fields=["value"])`, вернуть.
3. `apps/accounts/services.py::create_organization(name, slug, timezone)` создаёт организацию и обе строки счётчиков.

**Тесты:** значения идут подряд; после отката транзакции следующий вызов даёт то же число; 20 параллельных потоков получают 20 уникальных значений подряд (рецепт из 09-testing).

---

## T-1.2 Идемпотентность
**Зависит от:** T-0.5
**Читать:** 04-api-conventions §4.3, ADR-0007

**Сделать:**
1. Модель `IdempotencyRecord` в `apps/core`.
2. `apps/core/idempotency.py`: декоратор `idempotent` для методов APIView. Алгоритм строго по §4.3. Запись создаётся и обновляется **вне** бизнес-транзакции: во view транзакции нет, потому что `ATOMIC_REQUESTS=False`, а сервис открывает свою.
3. `canonical_json`: `json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False)`; пустое тело = `{}`.
4. Заголовок должен быть UUID, иначе 422 `validation_error` на поле `Idempotency-Key`.
5. Beat-задача `core.purge_idempotency` (каждый час).
6. Helper `idempotent_schema` добавляет параметр `Idempotency-Key` в OpenAPI через `extend_schema`.

**Тесты:** все сценарии «Идемпотентность» из 09-testing на тестовом эндпоинте; 5xx удаляет запись; два параллельных запроса с одним ключом → один выполняется, второй получает 409 `idempotency_in_progress` или воспроизведённый ответ.

---

## T-1.3 Event и emit (без WebSocket)
**Зависит от:** T-1.1
**Читать:** 06-realtime §6.1–6.3, ADR-0006, ADR-0016

**Сделать:**
1. Модель `Event` в `apps/realtime` (`to_user_ids` — `ArrayField(BigIntegerField())`, default `list`, GIN-индекс).
2. `apps/realtime/services.py::emit(...)` строго по §6.3. `broadcast(event_id)` пока заглушка с логом DEBUG, настоящая отправка — в T-3.2.
3. `apps/realtime/selectors.py::visible_events(user, after, limit)` с правилом видимости из §6.3.
4. Enum `EventType` со всеми типами из §6.2.

**Тесты:** `emit` вне транзакции → `RuntimeError`; откат → нет `Event` и нет вызова broadcast (`django_capture_on_commit_callbacks`); `seq` растёт; видимость: admin видит `to_admins`, employee — нет; `to_user_ids` видят только перечисленные.

---

## T-1.4 Минимальный клиент Green API и доставка кодов
**Зависит от:** T-0.7
**Читать:** 05-auth §5.3, 07-whatsapp §7.4 (правила httpx), §7.8, ADR-0009

**Сделать:**
1. `apps/whatsapp/client.py::GreenApiClient(api_url, id_instance, token)` с единственным пока методом `send_message(chat_id, text) -> str` (возвращает `idMessage`). httpx, таймауты `(5, 20)`, путь с токеном маскируется в логах (event hook). Ошибки — `GreenApiError` с признаками `retryable` (ошибка соединения до отправки) и `ambiguous` (таймаут чтения, 5xx).
2. `apps/whatsapp/config.py::get_instance_credentials(id_instance)` читает env `GREEN_API_TOKEN__<id>`, `GREEN_API_URL__<id>`.
3. `apps/core/phones.py::to_wa_chat_id(e164) -> "996555430820@c.us"`.
4. `apps/accounts/otp.py`: `OtpDeliveryBackend`, `ConsoleBackend`, `GreenApiBackend`; выбор по `OTP_DELIVERY_BACKEND`. `prod.py` запрещает `console`.
5. Celery-задача `accounts.send_otp(challenge_id, code)`: отправка, `delivery_status = sent|failed`; повтор до 3 раз только при `retryable`, при `ambiguous` — без повтора.

**Тесты (respx):** успешная отправка; `retryable` → повтор; `ambiguous` → `failed` без повтора; токен не встречается в захваченных логах (`caplog`); console backend пишет код только при `DEBUG=True`.

---

## T-1.5 Коды подтверждения: request / verify / password set
**Зависит от:** T-1.4, T-0.6
**Читать:** 05-auth целиком, ADR-0013; контракт `/auth/otp/*`, `/auth/password/set`

**Сделать:**
1. Модели `Device` (с `verified_at`) и `OtpChallenge`.
2. `apps/accounts/otp_services.py`:
   - `request_otp(phone, purpose, device) -> OtpChallenge | FakeChallenge`: нормализация номера; проверка цели (activate — пароль ещё не задан; reset_password и login — пароль задан); при неподходящем или неизвестном номере вернуть фиктивный challenge (случайный uuid, ничего не сохранять и не отправлять); лимиты по §5.2; код `f"{secrets.randbelow(10**6):06d}"`; сохранить хеш; `on_commit(send_otp.delay(...))`;
   - `verify_otp(challenge_id, code) -> OtpVerifyResult`: неизвестный → `invalid_code`; истёк или попытки исчерпаны → `otp_expired`; неверный → `attempts += 1` (через `F()`), `invalid_code`; верный → атомарно `consumed_at`; далее по цели: `login` → `Device.verified_at = now`, `phone_verified_at`, выдать токены; `activate`/`reset_password` → `password_setup_token` в Redis (10 мин, `user_id:device_id`);
   - `set_password(token, password) -> TokenPair`: `GETDEL`; валидаторы Django; `set_password`; для `reset_password` — `token_version += 1` и `verified_at = null` у всех устройств; текущее устройство → `verified_at = now`; выдать токены.
3. Throttle-классы по §4.6.
4. Эндпоинты по контракту, пути в `IMPLEMENTED_PATHS`.

**Тесты:** полный сценарий активации; сброс пароля отзывает старые токены; неизвестный номер → 202 без записи и без отправки; 6-я попытка → `otp_expired`; повторное использование кода → `invalid_code`; `password_setup_token` одноразовый; лимит повторной отправки 60 с → 429 с `meta.retry_after`; код нигде не хранится в открытом виде (проверить поля модели и логи).

---

## T-1.6 Вход по паролю, refresh, logout
**Зависит от:** T-1.5
**Читать:** 05-auth §5.1 B, §5.4, §5.5; контракт `/auth/login`, `/auth/refresh`, `/auth/logout`

**Сделать:**
1. `apps/accounts/tokens.py`: наследник `RefreshToken` с claims `org_id`, `role`, `device_id`, `token_version`. Функция `issue_tokens(user, device) -> TokenPair`.
2. `apps/accounts/authentication.py::VersionedJWTAuthentication`: стандартная проверка + сверка `token_version` и `is_active` → иначе 401 `token_invalid`. `last_seen_at` обновляется не чаще раза в 5 минут (`update()` без сигналов).
3. `services.login(phone, password, device)`:
   - нормализация номера;
   - пользователя нет → `make_password` на фиктивном пароле (выравнивание времени) → `invalid_credentials`;
   - пароль не задан → `account_not_activated`;
   - неверный пароль или `is_active=False` → `invalid_credentials`;
   - upsert Device, `revoked_at = null`;
   - устройство доверенное → `issue_tokens` (200);
   - иначе `request_otp(purpose="login")` → 202 `OtpChallenge`.
4. `refresh`: ротация + blacklist; устройство не отозвано, `token_version` совпадает.
5. `logout`: blacklist refresh, `Device.revoked_at = now` (`verified_at` не трогать).
6. Throttle `/auth/login` по §4.6.

**Тесты:** доверенное устройство → 200; новое → 202 и отправка кода; неверный пароль и неизвестный номер дают одинаковый ответ; не активирован → `account_not_activated`; ротация refresh (старый → 401); logout → refresh 401, при повторном входе с того же устройства код не нужен; `token_version += 1` → access сразу 401; throttle.

---

## T-1.7 /me
**Зависит от:** T-1.6

**Сделать:** `GET /api/v1/me` по схеме `Me`. `active_order_id` пока всегда `null`: реальное значение и тест на него добавляются в T-2.3. Permission `HasOrganization` (403 `no_organization`).

**Тесты:** admin и employee получают свою роль и организацию; суперпользователь без организации → 403 `no_organization`.

---

## T-1.8 Районы
**Зависит от:** T-1.7
**Читать:** 02-domain-model (District), контракт `/districts`

**Сделать:** модель, selector `active_districts(org)`, эндпоинт без пагинации, сортировка `sort_order, name`.

**Тесты:** неактивные не отдаются; районы другой организации не видны; уникальность имени без учёта регистра.

---

## T-1.9 Контакты
**Зависит от:** T-1.8, T-1.2
**Читать:** 02-domain-model (contacts), контракт `/contacts*`

**Сделать:**
1. Модели `Contact`, `ContactPhone`, миграция с `TrigramExtension()` и GIN-индексом.
2. `IsAdmin` permission в `apps/accounts/permissions.py`.
3. `services.create_contact(actor, display_name, phone, note)`: нормализация; номер уже есть в организации → 409 `contact_phone_exists` с `meta.contact_id`.
4. `selectors.search_contacts(org, query)`: пусто → все по `-created_at`; ≥ 3 цифр в запросе → `phones__e164__contains`; иначе `display_name__trigram_similar | display_name__icontains`; `distinct()`, prefetch phones.
5. `has_whatsapp_chat` = `wa_chat_id is not null`.
6. `POST` с `@idempotent`.

**Тесты:** employee → 403; дубль номера → 409; поиск по имени и по цифрам; изоляция организаций.

---

## T-1.10 Django admin и demo-данные
**Зависит от:** T-1.9

**Сделать:**
1. Admin для Organization, User (создание **без пароля**: телефон, имя, роль; действия «Выйти на всех устройствах» → `token_version += 1` + `verified_at = null` у устройств; «Деактивировать»), Device (только чтение), District, Contact (inline phones). Путь из env `DJANGO_ADMIN_PATH`.
2. Команда `python manage.py seed_demo`: организация «Demo», admin `+996700000001`, два сотрудника, районы Ош/Манас/Ноокат/Пуш, три контакта из макета (Алексей Миронов, Алина Ким, Мария Ли). Пользователям demo сразу задаются пароли (печатаются в консоль, случайные), а их устройства — нет: при первом входе придёт код в консоль. Команда идемпотентна и отказывается работать при `DEBUG=False` без флага `--force`.

**Критерии приёмки:** после `seed_demo` можно пройти вход с кодом из консоли и получить районы и контакты.
