# 09. Тестирование

## 9.1 Инструменты
pytest + pytest-django, factory-boy (фабрики в `apps/<app>/tests/factories.py`), freezegun (время), respx (моки httpx для Green API), pytest-cov. Тестовая БД — PostgreSQL из compose.

`conftest.py` в `backend/` содержит фикстуры: `org`, `admin_user`, `employee`, `employee2`, `district`, `contact`, `api_client(user)` (APIClient с JWT), `idem()` (новый `Idempotency-Key`).

## 9.2 Уровни
1. **policy** — чистые функции, таблично-параметризованные тесты: все пары (роль, статус, действие, я исполнитель или нет) → ожидаемый результат. Матрица должна быть полной, её генерирует `itertools.product`.
2. **services** — переходы, журнал, события, ошибки, версии.
3. **API** — коды ответов, формат ошибок, видимость полей, пагинация, идемпотентность.
4. **concurrency** — на настоящих параллельных соединениях.
5. **contract** — сверка OpenAPI.

## 9.3 Обязательные сценарии заказов (минимум, без них фаза 2 не принимается)

Видимость:
- сотрудник видит `new` в `limited`: `description`, `address`, `contact` равны `null`, телефон клиента не встречается в сыром JSON-ответе;
- сотрудник не видит чужой `in_progress`/`review`/`completed` ни в списке, ни в detail (404);
- после `take` тот же сотрудник получает `full`;
- администратор всегда получает `full`.

Переходы:
- все допустимые переходы из таблицы 03-orders §3.1 успешны и пишут `OrderTransition`, `version += 1` и одно `Event`;
- все недопустимые возвращают 409 `invalid_transition` (параметризовано по полной матрице);
- `return` без `reason` → 422;
- `return to_pool=false` при занятом исполнителе → 409 `assignee_busy`;
- `return to_pool=true` → `new`, исполнитель снят, заказ снова виден всем;
- `edit` с устаревшей `version` → 409 `version_conflict` + `meta.current_version`.

Конкурентность (`@pytest.mark.django_db(transaction=True)`):
- **10 сотрудников × 1 заказ**: ровно один 200, девять 409 `order_not_available`, в БД один исполнитель и один переход `take`;
- **1 сотрудник × 5 заказов одновременно**: ровно один успех, остальные 409 `employee_has_active_order`;
- **страховочный индекс**: прямая вставка второго `in_progress` заказа тому же assignee в обход сервиса → `IntegrityError`.

Рецепт конкурентного теста:
```python
import threading
from django.db import connection

def run_parallel(fns):
    barrier = threading.Barrier(len(fns))
    results = [None] * len(fns)
    def worker(i, fn):
        try:
            barrier.wait()
            results[i] = fn()
        except Exception as e:           # noqa: BLE001
            results[i] = e
        finally:
            connection.close()           # у каждого потока своё соединение
    threads = [threading.Thread(target=worker, args=(i, f)) for i, f in enumerate(fns)]
    for t in threads: t.start()
    for t in threads: t.join(timeout=30)
    return results
```
Вызывать **сервис** (`take_order`), а не APIClient: так быстрее и параллелизм честный. Отдельный API-тест проверяет только преобразование ошибок в HTTP.

Назначение:
- `assign` из `new` и передача из `in_progress`: прежний исполнитель сразу получает 404, событие получают оба;
- `assign` на admin, неактивного пользователя, пользователя другой организации или текущего исполнителя → 422;
- `assign` на занятого сотрудника (в том числе занятого только дополнительным заказом) → 409 `employee_has_active_order` + `meta.active_order_ids`;
- `unassign` без причины → 422; после `unassign` заказ снова `new` и `limited` для бывшего исполнителя.

Запросы («Запросы» у администратора):
- каждый вид (`extra_order`, `cancel`, `change`, `release`) в каждом статусе заказа: создать можно только там, где разрешено таблицей §3.8;
- `extra_order`: свободный сотрудник не может его создать (он берёт заказ сам); после одобрения у сотрудника два заказа в работе, второй с `is_extra=true`; `take` при этом запрещён; запросы других сотрудников на тот же заказ → `expired`; основной заказ отправлен на проверку и возвращён тому же исполнителю — ок; дополнительный возвращён — ок без проверки занятости;
- одобрение применяет эффект в той же транзакции: при ошибке эффекта запрос не становится `approved`;
- смена исполнителя, завершение или отмена заказа переводят pending-запросы в `expired`;
- employee видит только свои запросы; admin видит все и получает `allowed_actions = [approve, reject]`.

Вход (05-auth):
- активация: код → `password_setup_token` → пароль → токены;
- новое устройство → 202 и код; доверенное → 200;
- неизвестный номер в `otp/request` → 202 без отправки и без записи в БД;
- лимиты попыток и повторной отправки; одноразовость кода и `password_setup_token`;
- сброс пароля отзывает все токены и доверие устройств.

Идемпотентность:
- повтор `POST /orders` с тем же ключом и телом возвращает тот же ответ и `Idempotent-Replayed: true`, в БД один заказ;
- тот же ключ с другим телом → 422 `idempotency_key_reused`;
- без ключа → 428;
- повтор `take` после 409 возвращает тот же 409.

Realtime:
- `emit` вне транзакции → `RuntimeError`;
- откат транзакции не создаёт `Event` и не делает broadcast (мок channel layer + `captureOnCommitCallbacks`);
- replay учитывает аудиторию: сотрудник не получает `order.submitted` чужого заказа;
- WebSocket-тесты через `channels.testing.WebsocketCommunicator`: неверный тикет → close 4401, повтор тикета → 4401, replay по `after`, `resync_required`.

## 9.4 Правила
- Тест пишется вместе с кодом в той же задаче.
- Никаких `time.sleep` в тестах, кроме конкурентных, где вместо них используется Barrier.
- Внешняя сеть в тестах запрещена (`respx` в строгом режиме, `pytest-socket` с разрешением только для localhost/db/redis).
- Покрытие `apps/orders`, `apps/core`, `apps/realtime` ≥ 90%, общее ≥ 85%.
