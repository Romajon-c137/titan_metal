# Фаза 2 — Заказы, назначение, «Запросы»

Главная фаза. Во всех задачах читать **03-orders целиком** и ADR-0003, ADR-0005, ADR-0012, ADR-0014, ADR-0017.

---

## T-2.1 Модели заказов и запросов
**Зависит от:** T-1.9, T-1.3

**Сделать:**
1. `apps/orders/enums.py`: `OrderStatus`, `OrderAction` (`create`, `edit`, `take`, `assign`, `unassign`, `submit`, `approve`, `return`, `cancel`), `RequestKind`, `RequestStatus`, `ACTIVE_STATUS = OrderStatus.IN_PROGRESS`.
2. `Order`, `OrderTransition`, `OrderRequest` строго по 02-domain-model, **все** constraints и индексы с указанными именами. `OrderRequest` создаётся в этой же задаче, чтобы FK `OrderTransition.request` вошёл в первую миграцию.
3. FK `Order.conversation` появится только в фазе 6. Сейчас добавить `conversation_id = BigIntegerField(null=True)` **без** FK с комментарием `# FK to conversations.Conversation added in T-6.1`.
4. `OrderTransition` неизменяемый: `save()` при существующем `pk` → `RuntimeError`, `delete()` → `RuntimeError`. Admin — только чтение.

**Тесты (на уровне БД, без сервисов):**
- два основных (`is_extra=false`) `in_progress` у одного assignee → `IntegrityError`; основной + дополнительный (`is_extra=true`) — допустимо;
- `new` с `is_extra=true` → `IntegrityError`;
- `new` с assignee → `IntegrityError`;
- `in_progress` без assignee → `IntegrityError`;
- дубль `number` в организации → `IntegrityError`, в разных организациях допустим;
- два `pending` запроса одного вида по заказу от одного автора → `IntegrityError`; от разных авторов — допустимо; `pending` + `rejected` одного автора — допустимо;
- `kind=change` без `changes` → `IntegrityError`.

**Критерии приёмки:** миграция содержит `AddConstraint`/`AddIndex` для всех пунктов из 02-domain-model.

---

## T-2.2 Policy заказов и полная матрица прав
**Зависит от:** T-2.1
**Читать:** 03-orders §3.1–3.3, §3.8 (таблица видов запросов)

**Сделать** (`apps/orders/policy.py`, без запросов в БД, только атрибуты объектов):
```python
TRANSITIONS: dict[OrderAction, frozenset[OrderStatus]]            # действие → допустимые from-статусы
REQUEST_ALLOWED_STATUSES: dict[RequestKind, frozenset[OrderStatus]]
def access_level(user, order) -> Literal["limited", "full"] | None
def can(user, action, order) -> bool
def assert_can(user, action, order) -> None                         # бросает DomainError
def can_request(user, kind, order) -> bool                          # без учёта pending (это БД)
def assert_can_request(user, kind, order) -> None
def allowed_actions(user, order, *, pending_kinds: set[RequestKind], actor_has_active: bool) -> list[str]
```
Порядок проверок в `assert_can` (важен для правильных кодов):
1. `access_level is None` → `NotFound`;
2. роль не подходит (take — не employee; edit/assign/unassign/approve/return/cancel — не admin) → `Forbidden("forbidden_role")`;
3. submit не исполнителем → `Forbidden("not_assignee")`;
4. статус не допускает действие → `Conflict("invalid_transition")`.

В `assert_can_request` тот же порядок, `not_assignee` — если заказ видим, но пользователь не исполнитель. Для `extra_order` условие «есть заказ в работе» проверяет сервис (нужна БД), policy проверяет только роль и статус `new`.

`allowed_actions`: для employee на заказе `new` — `take`, если `not actor_has_active`, иначе `request_extra_order` (если его нет в `pending_kinds`). `request_<kind>` включается, если `can_request` и `kind not in pending_kinds`.

**Тесты:** параметризованная матрица `itertools.product(roles, statuses, actions, is_assignee)` с ожиданием из **явной таблицы-эталона в тесте** (не вычислять ожидание той же логикой); такая же матрица для видов запросов; все комбинации `access_level`.

---

## T-2.3 Selectors
**Зависит от:** T-2.2
**Читать:** 03-orders §3.4

**Сделать:**
1. `visible_orders(user)` с `select_related`/`prefetch_related` из §3.4, включая Prefetch pending-запросов.
2. `filter_orders(qs, *, statuses, district_id, assignee)`: `status` через запятую с проверкой по enum (неверное значение → `ValidationFailed` на поле `status`); `assignee="me"`; числовой `assignee` у employee → 403 `forbidden_role`.
3. `get_visible_order(user, order_id)` → `NotFound`.
4. `order_counts(user)` одним запросом.
5. `active_order_ids(user) -> list[int]` (основной первым); подключить в `/me`.
6. `employees_for_assign(admin, query)` с аннотацией `active_order_ids` (ArrayAgg в Subquery), сортировка: свободные первыми, затем по имени.

**Тесты:** видимость из 09-testing; `order_counts` — 1 запрос; `/me.active_order_ids` у сотрудника с одним и с двумя заказами в работе; `employees_for_assign` не включает admin и неактивных, свободные идут первыми.

---

## T-2.4 Сериализаторы limited / full
**Зависит от:** T-2.3
**Читать:** 03-orders §3.3; контракт `Order`

**Сделать:**
1. `OrderFullSerializer` — все поля схемы `Order`.
2. `OrderLimitedSerializer` — явный whitelist: `id, number, status, title, district, version, created_at`, остальные поля схемы — `null`. **Не** наследовать от Full: при наследовании новое поле легко утечёт в limited.
3. `serialize_order(user, order) -> dict` выбирает сериализатор по `policy.access_level`, добавляет `access` и `allowed_actions`.
4. `ContactBrief.primary_phone` и `pending_request_kinds` берутся из prefetch, без лишних запросов.
5. Для drf-spectacular оба сериализатора описываются одной схемой `Order`.

**Тесты:** у limited и full одинаковый набор ключей, равный `required` из контракта; скрытые поля в limited — `None`; телефон и адрес не встречаются в `json.dumps(limited)`.

---

## T-2.5 Сервисы create / edit
**Зависит от:** T-2.4
**Читать:** 03-orders §3.5, §3.6; 06-realtime §6.2

**Сделать:**
1. Инфраструктура сервисов: `_lock_order(actor, order_id)`, `_lock_users(ids)` (сортировка по id), `apps/orders/events.py::audience_for(order, before_status, prev_assignee_id)`.
2. `_create_order(...)` и публичный `create_order(...)`: проверки district/contact/conversation → `ValidationFailed` с полем; `number` после проверок; журнал `create`; `emit("order.created", to_all=True)`.
3. `_apply_edit(order, actor, fields, request=None)` и `edit_order(...)` с проверкой `version` (только в публичном сервисе); `changes` только по реально изменённым полям; пустой edit — без записи и без события.
4. `strip()` и проверка длины для `title`, `address`, `description`.
5. `expire_pending_requests(order, actor, exclude_request_id=None)` — заглушка без логики до T-2.11 (сигнатура финальная).

**Тесты:** создание пишет заказ + переход + событие, номера подряд с `ORDER_NUMBER_START`; чужой район или контакт → 422 с правильным полем; employee → 403; edit с неверной версией → 409 + `current_version`; пустой edit не меняет version.

---

## T-2.6 Переходы take / assign / unassign / submit / approve / return / cancel
**Зависит от:** T-2.5
**Читать:** 03-orders §3.1, §3.5 (алгоритмы take и assign — дословно), §3.7; 01-system §1.5

**Сделать:**
1. Для каждого действия внутренняя `_apply_<action>(order, actor, ..., request=None)` и тонкая публичная обёртка. Общий helper для шага «сохранить + журнал + expire + emit».
2. `take_order` — точно по алгоритму §3.5 (блокировка строки `User`, проверка **любого** `in_progress`, savepoint, `IntegrityError` → 409, `meta.active_order_ids`).
3. `_apply_assign(..., as_extra=False)` и `assign_order` — по §3.5: роль и активность назначаемого (422 на `assignee_id`), тот же исполнитель → 422, занятость (любой `in_progress`) → 409 при `as_extra=False`; `is_extra = as_extra`; при передаче — `changes: {"assignee_id": [old, new]}`; pending-запросы → `expired`.
4. `unassign_order`: `reason` обязателен; `assignee=None`, `taken_at=None`, `is_extra=False`, `last_return_reason=reason`; pending → `expired`.
5. `submit_order`, `approve_order`, `return_order` (оба режима; `assignee_busy` только для основного заказа, дополнительный возвращается без проверки; при `to_pool` — `is_extra=False`), `cancel_order` — по таблице §3.1. `expired` — по `EXPIRING_ACTIONS`.
6. События: `order.taken`, `order.assigned`, `order.unassigned`, `order.submitted`, `order.approved`, `order.returned`, `order.cancelled`. Аудитория только через `audience_for`.

**Тесты:** все допустимые переходы (поля, даты, журнал, `version`, одно событие с правильной аудиторией — при передаче в `to_user_ids` оба исполнителя); вся матрица недопустимых → `invalid_transition`; assign на admin → 422; assign на занятого → 409; сценарии `return` из 09-testing; submit чужого заказа сотрудником → 404; прежний исполнитель после передачи получает 404 на detail.

---

## T-2.7 Конкурентные тесты заказов
**Зависит от:** T-2.6
**Читать:** 09-testing §9.3 (конкурентность, рецепт)

**Сделать:** `apps/orders/tests/test_concurrency.py`, `@pytest.mark.django_db(transaction=True)`:
1. 10 сотрудников × 1 заказ → ровно 1 успех, 9 `order_not_available`.
2. 1 сотрудник × 5 заказов → ровно 1 успех, 4 `employee_has_active_order`.
3. 5 сотрудников × 5 заказов, каждый пытается взять все в случайном порядке → у каждого сотрудника не больше одного `in_progress`, у каждого заказа один исполнитель, число `take` в журнале равно числу `in_progress`.
4. `take` сотрудником и одновременный `assign` этого же сотрудника на другой заказ → ровно один успех.
5. Два администратора одновременно одобряют запросы `extra_order` двух разных сотрудников на один заказ → ровно один `approved`, второй получает 409 `request_not_applicable` или уже `expired`; у заказа один исполнитель.
6. `assign` одного заказа двум разным сотрудникам одновременно → оба могут пройти последовательно (второй — передача), но итоговый исполнитель один, а `version` вырос на 2; ни одного deadlock.
7. Параллельные `approve` и `cancel` одного заказа на проверке → ровно один успех.
8. Параллельный `create_order` × 20 → 20 уникальных номеров без пропусков.
Каждый тест повторяется 5 раз (`@pytest.mark.parametrize("attempt", range(5))`).

**Критерии приёмки:** 10 прогонов подряд зелёные.

---

## T-2.8 API заказов и сотрудников
**Зависит от:** T-2.6, T-1.2
**Читать:** контракт `/orders*`, `/employees`; 04-api-conventions

**Сделать:**
1. `OrderListCreateView` (`GET` с фильтрами и `CursorPage`; `POST` admin + `@idempotent`), `OrderDetailView` (`GET`, `PATCH` + `@idempotent`), `OrderActionView` для `take/assign/unassign/submit/approve/return/cancel`: один класс с таблицей action → (сервис, input-сериализатор), `@idempotent`.
2. Input-сериализаторы: `OrderCreateInput`, `OrderEditInput`, `AssignInput`, `CommentInput`, `ReasonInput`, `ReturnInput` — только формат.
3. `GET /employees` (admin) через `employees_for_assign`.
4. Ответ с заказом — через `serialize_order(request.user, order)`. Throttle `take` 30/мин.
5. `extend_schema` на каждом методе; пути в `IMPLEMENTED_PATHS`.

**Тесты:** по каждому эндпоинту успех и каждая ошибка из контракта (`status`/`code`); без `Idempotency-Key` → 428; повтор take возвращает сохранённый ответ; пагинация; список из 20 заказов — не больше 7 запросов к БД.

---

## T-2.9 counts и transitions
**Зависит от:** T-2.8

**Сделать:** `GET /orders/counts`, `GET /orders/{id}/transitions` (admin — любой; employee — только если он **текущий** исполнитель, иначе 404; порядок `created_at asc`).

**Тесты:** счётчики для admin и employee различаются корректно; сотрудник не видит историю заказа в `new`, чужого и переданного другому.

---

## T-2.10 Запросы: policy, selectors, сериализатор
**Зависит от:** T-2.9
**Читать:** 03-orders §3.8; контракт `OrderRequest`

**Сделать:**
1. `apps/orders/request_policy.py`: `can_view_request(user, req)` (admin — все в организации; employee — `author = я`), `request_allowed_actions(user, req)`.
2. `apps/orders/request_selectors.py`: `visible_requests(user)` (`select_related("order", "author", "resolved_by")`), фильтры `status`/`kind` через запятую (проверка по enum) и `order_id`, `request_counts(user) -> {"pending": n}`.
3. `OrderRequestSerializer` по схеме: `order` — всегда `OrderRef`, даже если автор больше не видит заказ (в `OrderRef` нет чувствительных полей).

**Тесты:** employee не видит чужие запросы (404); после потери доступа к заказу автор всё ещё видит свой запрос, а `order` содержит только `OrderRef`.

---

## T-2.11 Запросы: сервисы
**Зависит от:** T-2.10
**Читать:** 03-orders §3.5 (двухуровневая структура), §3.8; 01-system §1.5

**Сделать** (`apps/orders/request_services.py`):
1. `create_request` по §3.8: блокировка заказа, `assert_can_request`, для `extra_order` — блокировка строки автора и проверка, что у него есть заказ `in_progress`; валидация `changes` (хотя бы одно поле отличается от текущего; `district_id` — активный район организации); `from` в `changes`; `IntegrityError` по `one_pending_request_per_kind` → 409 `request_already_pending`; событие `order_request.created`.
2. `approve_request` по §3.8: блокировки заказ → запрос; `request_not_pending`; проверка применимости (автор всё ещё исполнитель, статус заказа допускает эффект) → `request_not_applicable`; эффект через `_apply_cancel` / `_apply_unassign` / `_apply_edit` / `_apply_assign(as_extra=author_has_active)` с `request=req` (исключение текущего запроса из expire — через `exclude_request_id`); поля решения; событие `order_request.resolved`.
3. `reject_request` (причина 3..500), `withdraw_request` (только автор).
4. Реализовать `expire_pending_requests` (заменить заглушку из T-2.5): `UPDATE` pending-запросов заказа (кроме `exclude_request_id`) → `expired`, `resolved_at`, `resolution_comment = "Автоматически: заказ <действие>"`; событие на каждый запрос.

**Тесты:** все четыре вида от создания до одобрения; эффекты (отмена, снятие, правка, назначение дополнительного заказа с `is_extra=true`; одобрение `extra_order` автору, который к этому моменту освободился, → заказ основной, `is_extra=false`); запросы других сотрудников на тот же заказ → `expired`; `request_already_pending`; одобрение после того, как заказ завершён → 409 `request_not_applicable`, запрос остаётся `pending`; `reject` без причины → 422; `withdraw` чужого → 404 (невидим) или 403 (если видит admin); передача, снятие, approve, cancel и return to_pool переводят pending в `expired`, а одобряемый запрос при этом не истекает.

---

## T-2.12 Запросы: конкурентность и API
**Зависит от:** T-2.11
**Читать:** контракт `/orders/{id}/requests`, `/order-requests*`

**Сделать:**
1. Эндпоинты по контракту, все POST с `@idempotent`. Пути в `IMPLEMENTED_PATHS`.
2. Конкурентные тесты: одновременные `approve` и `reject` одного запроса → ровно один успех; одобрение запроса `cancel` одновременно с `approve` заказа администратором → итоговое состояние согласовано (либо заказ отменён и запрос `approved`, либо заказ завершён и запрос `expired`/`request_not_applicable`); два одновременных `create_request` одного вида → один успех, второй `request_already_pending`.

**Тесты API:** каждый код ошибки из контракта; фильтры списка; `counts`; `allowed_actions` для admin и автора.

---

## T-2.13 End-to-end сценарий
**Зависит от:** T-2.12

**Сделать:** `apps/orders/tests/test_e2e_flow.py` — один тест только через HTTP (APIClient):
1. admin создаёт заказ «Ремонт кондиционера» (Ош).
2. employee1 видит его в `?status=new` c `access=limited`, без адреса и телефона; `allowed_actions == ["take"]`.
3. employee1 берёт заказ → `full`; `/me.active_order_ids == [id]`; employee2 получает 404 на detail и 409 на take.
4. admin создаёт второй заказ, открывает `/employees`: employee1 занят, employee2 свободен; назначает второй заказ employee2.
5. admin создаёт третий заказ. employee1 (занят первым) видит у него `allowed_actions == ["request_extra_order"]`, а `take` → 409. employee1 отправляет `extra_order` на третий заказ и `change` (новый адрес) по первому; admin видит оба в `/order-requests?status=pending`, `counts.pending == 2`.
6. admin одобряет `change` → адрес первого заказа изменён; одобряет `extra_order` → третий заказ у employee1 в работе с `is_extra=true`, `/me.active_order_ids` содержит два id; `/employees` показывает employee1 занятым.
7. employee1 submit первого → `review`; admin return (to_pool=false) → `in_progress`; employee1 submit; admin approve → `completed`. employee1 submit третьего, admin approve.
8. employee2 отправляет запрос `release`; admin одобряет → заказ снова `new`, employee2 его больше не видит полностью (`limited`).
9. Проверить журнал переходов и последовательность `Event` через `visible_events` для каждого участника.

**Критерии приёмки:** тест зелёный. Отчёт по фазе: список эндпоинтов и `IMPLEMENTED_PATHS`. После этого Flutter-исполнитель подключает заказы и «Запросы».
