# 05. Аутентификация, сессии, роли

Решение: ADR-0013 (телефон + пароль + подтверждение устройства кодом через WhatsApp).

## 5.1 Сценарии

Сотрудников заводит администратор: телефон, имя, роль, **без пароля** (в v1 через Django admin, API управления — фаза 9). Самостоятельной регистрации нет.

### A. Первый вход (активация)
```text
1. POST /auth/otp/request {phone, purpose:"activate", device}   → 202 {challenge_id, expires_at, resend_available_at}
      сервер отправляет 6-значный код в WhatsApp на этот номер
2. POST /auth/otp/verify  {challenge_id, code}                   → 200 {password_setup_token}
3. POST /auth/password/set {password_setup_token, password}      → 200 TokenPair
      пароль задан, phone_verified_at и Device.verified_at проставлены
```

### B. Обычный вход
```text
POST /auth/login {phone, password, device}
  ├─ устройство доверенное (Device.verified_at != null) → 200 TokenPair
  └─ новое устройство                                    → 202 {challenge_id, ...}, код уже отправлен
        POST /auth/otp/verify {challenge_id, code}        → 200 TokenPair, устройство становится доверенным
```

### C. Сброс пароля
То же, что A, с `purpose:"reset_password"`. После `password/set` увеличивается `token_version`, все устройства теряют доверие, и текущее устройство снова подтверждается этим же кодом.

### Ответ `/auth/otp/verify`
Одна схема `OtpVerifyResult`: `{tokens: TokenPair | null, password_setup_token: string | null}`. Для `login` заполнено `tokens`, для `activate`/`reset_password` — `password_setup_token`.

## 5.2 Правила безопасности
- **Нет перебора номеров.** `otp/request` для неизвестного, неактивного номера или неподходящей цели (`activate` для уже активированного пользователя) отвечает тем же `202` с фиктивным `challenge_id` и ничего не отправляет. Последующий `verify` вернёт `invalid_code`.
- **Одинаковые ответы при входе.** Неверный телефон и неверный пароль дают одинаковый `401 invalid_credentials` за одинаковое время (для неизвестного телефона всё равно считается хеш). Пользователь без пароля (не активирован) получает `401 account_not_activated`: это допустимо, потому что номер такого пользователя всё равно подтверждается кодом.
- **Код.** 6 цифр из `secrets.randbelow`. Хранится `hmac_sha256(OTP_HMAC_KEY, challenge_id + code)`, сравнение через `hmac.compare_digest`. Живёт 5 минут, 5 попыток. После исчерпания попыток challenge «сгорает» (`410 otp_expired`).
- **Лимиты.** Повторная отправка на номер не чаще раза в 60 с (`429 rate_limited`, `meta.retry_after`), не больше 5 кодов в час на номер и 20 в час на IP.
- **Одноразовость.** `consumed_at` ставится атомарно (`UPDATE ... WHERE consumed_at IS NULL`). Повторный verify → `invalid_code`.
- **Привязка к устройству.** `challenge.device_id` должен совпадать с устройством, которое затем получает токены.
- **`password_setup_token`.** Одноразовый, 10 минут, Redis `GETDEL`.

## 5.3 Доставка кода
- `apps/accounts/otp.py` содержит `OtpDeliveryBackend` с методом `send(phone, code, purpose)`.
- `ConsoleBackend` (dev/test) пишет код в лог уровня WARNING, только при `DEBUG=True`.
- `GreenApiBackend` (prod) ставит Celery-задачу `accounts.send_otp(challenge_id, code)` через `on_commit`. Код передаётся аргументом задачи и нигде не хранится в открытом виде. Задача отправляет `sendMessage` на `<digits>@c.us` с текстом «Код для входа в <Организация>: 123456. Никому не сообщайте его.»
- Выбор backend'а: env `OTP_DELIVERY_BACKEND=console|green_api`. `prod.py` запрещает `console`.
- Результат отправки записывается в `delivery_status`. Автоповтора нет (ADR-0009): пользователь нажмёт «Отправить ещё раз».
- Отправка идёт с рабочего номера через API и не конфликтует с webhook Node-прототипа. Поэтому в prod она работает с фазы 1.

## 5.4 Токены (simplejwt)

| Параметр | Значение |
|---|---|
| Access TTL | 15 минут |
| Refresh TTL | 30 дней |
| `ROTATE_REFRESH_TOKENS` | True |
| `BLACKLIST_AFTER_ROTATION` | True (`rest_framework_simplejwt.token_blacklist` в INSTALLED_APPS) |
| `UPDATE_LAST_LOGIN` | False (last_seen_at обновляем сами, не чаще раза в 5 мин) |
| Алгоритм | HS256, ключ `JWT_SIGNING_KEY` из env, отдельный от `SECRET_KEY` |
| Claims | `user_id`, `org_id`, `role`, `device_id`, `token_version` |

Кастомный `JWTAuthentication` сверяет `token_version` и `is_active` с БД и при несовпадении отвечает 401 `token_invalid`. Увеличивают `token_version`: смена или сброс пароля, деактивация, «выйти на всех устройствах». Вместе с ним сбрасывается `Device.verified_at` у всех устройств пользователя.

Роль в claim нужна только клиенту. На сервере права всегда проверяются по `user.role` из БД.

**Гонка refresh.** Клиент выполняет refresh single-flight: одновременно идёт один запрос, остальные ждут. Сервер grace-период не делает.

## 5.5 Устройства
- `device: {device_id, platform, app_version}` передаётся в `login`, `otp/request`, `password/set`. Upsert в `Device`.
- `POST /auth/logout` блокирует refresh-токен и ставит `Device.revoked_at`. **Доверие устройства сохраняется**: следующий вход с этого телефона не потребует кода.
- «Выйти на всех устройствах» (Django admin, позже API): `token_version += 1`, у всех устройств `verified_at = null`.

## 5.6 Проверка прав в DRF
- `DEFAULT_PERMISSION_CLASSES = [IsAuthenticated, HasOrganization]`.
- `IsAdmin` — для admin-эндпоинтов. Проверки по конкретному объекту делает `policy`.
- Django admin (`/admin/`) доступен только `is_staff`, путь из env `DJANGO_ADMIN_PATH`.

## 5.7 Пароли
- Argon2 первым в `PASSWORD_HASHERS`.
- Стандартные валидаторы Django, минимальная длина 8. Ошибки валидатора отдаются как `422 validation_error` на поле `password`.
- Сброс пароля делает сам пользователь по сценарию C. Администратор может только деактивировать пользователя или сбросить устройства.

## 5.8 Коды ошибок auth

| code | HTTP |
|---|---|
| `invalid_credentials` | 401 |
| `account_not_activated` | 401 |
| `token_invalid` | 401 |
| `invalid_code` | 422 |
| `otp_expired` | 410 |
| `rate_limited` | 429 |
