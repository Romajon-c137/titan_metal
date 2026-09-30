# 03. Заказы: состояния, права, видимость, конкурентность, запросы

Связанные решения: ADR-0003, ADR-0005, ADR-0012, ADR-0014.

## 3.1 Машина состояний

```text
                     create (admin)
                          │
                          ▼
   ┌──────────────────►  new  ───────────────── cancel (admin) ───────────┐
   │                    │   │                                             │
   │ return to_pool     │   │ take (employee)                             │
   │ (admin)            │   │ assign (admin → сотрудник)                  │
   │                    │   ▼                                             ▼
   │  unassign (admin)  in_progress ◄──┐ assign (передача, admin)     cancelled
   │◄───────────────────┤  │  ▲  └─────┘                                  ▲
   │                       │  │ return to_pool=false (admin)              │
   │            submit     │  │ (исполнитель свободен)                    │
   │          (assignee)   ▼  │                                           │
   └──────────────────── review ─────────────── cancel (admin) ───────────┘
                           │
                           │ approve (admin)
                           ▼
                       completed
```

Таблица переходов (единственный источник правды в коде — `apps/orders/policy.py::TRANSITIONS`):

| action | from | to | кто | тело запроса | побочные эффекты |
|---|---|---|---|---|---|
| `create` | — | `new` | admin | поля заказа | номер из счётчика |
| `edit` | `new`, `in_progress` | тот же | admin | изменённые поля + `version` | `changes` в журнал |
| `take` | `new` | `in_progress` | employee | — | `assignee = actor`, `taken_at` |
| `assign` | `new` | `in_progress` | admin | `assignee_id` | `assignee`, `taken_at` |
| `assign` | `in_progress` | `in_progress` | admin | `assignee_id` (≠ текущему) | смена `assignee`, `taken_at = now`; pending-запросы → `expired` |
| `unassign` | `in_progress` | `new` | admin | `reason` | `assignee = null`, `taken_at = null`, `last_return_reason`; pending-запросы → `expired` |
| `submit` | `in_progress` | `review` | assignee | `comment?` | `submitted_at` |
| `approve` | `review` | `completed` | admin | `comment?` | `completed_at`; pending-запросы → `expired` |
| `return` | `review` | `in_progress` | admin | `reason`, `to_pool=false` | `last_return_reason`, `submitted_at = null` |
| `return` | `review` | `new` | admin | `reason`, `to_pool=true` | `assignee = null`, `taken_at = null`, `submitted_at = null`, `last_return_reason`; pending-запросы → `expired` |
| `cancel` | `new`, `in_progress`, `review` | `cancelled` | admin | `reason` | `cancelled_at`; pending-запросы → `expired` |

`completed` и `cancelled` — конечные состояния. Любой другой переход → `409 invalid_transition`.

### Почему у `return` два режима
Активным считается только заказ в статусе `in_progress`. По макету, пока заказ на проверке, исполнитель может брать следующий. Поэтому:
- `return` с `to_pool=false`, исполнитель свободен → `in_progress` у того же исполнителя;
- `return` с `to_pool=false`, у исполнителя уже другой заказ в работе → `409 assignee_busy`, клиент предлагает «вернуть в общий список» или «назначить другому» (сначала `to_pool=true`, затем `assign`);
- `return` с `to_pool=true` → `new`.

### Правила `assign`
- `assignee_id` должен быть активным пользователем той же организации с ролью `employee`. Иначе `422 validation_error` на поле `assignee_id`: администратор исполнителем не бывает (Q4).
- Если у назначаемого уже есть другой заказ `in_progress` → `409 employee_has_active_order` с `meta.active_order_id`.
- При передаче (`in_progress → in_progress`) прежний исполнитель сразу теряет доступ к заказу и к чату клиента.

## 3.2 Роли и права

| Действие | admin | employee |
|---|---|---|
| Создать заказ | ✅ | ❌ |
| Редактировать | ✅ (`new`, `in_progress`) | ❌ (только через запрос `change`) |
| Список `new` | ✅ полные данные | ✅ ограниченные данные, все районы (Q2) |
| Чужой заказ не в `new` | ✅ | ❌ (404, а не 403: не раскрываем существование) |
| Свой заказ (assignee = я) | — | ✅ полные данные в любом статусе |
| `take` | ❌ `403 forbidden_role` (Q4) | ✅ |
| `assign`, `unassign` | ✅ | ❌ |
| `submit` | ❌ | ✅ только исполнитель |
| `approve`, `return`, `cancel` | ✅ | ❌ |
| История переходов | ✅ | ✅ только своего заказа |
| Создать запрос | ❌ | ✅ только исполнитель, см. §3.8 |

«Свой заказ» означает, что `assignee` **сейчас** равен текущему пользователю. После передачи другому или снятия с заказа прежний исполнитель заказ больше не видит.

`allowed_actions(user, order) -> list[str]` вычисляется в `policy.py` и возвращается в каждом ответе с заказом. Flutter не дублирует правила, а показывает кнопки из `allowed_actions`. Возможные значения: `edit`, `take`, `assign`, `unassign`, `submit`, `approve`, `return`, `cancel`, `request_extra_work`, `request_cancel`, `request_change`, `request_release`.
- `take` и `assign` попадают в список по статусу и роли. Занятость сотрудника проверяет сервер при выполнении. `GET /me` отдаёт `active_order_id`, чтобы клиент заранее показал «Есть заказ в работе» (как в макете).
- `request_*` появляется, только если статус допускает этот вид запроса (§3.8) и по нему нет запроса в `pending`.

## 3.3 Видимость полей

Одна схема `Order` в API и поле `access: "limited" | "full"` (ADR-0005).

| Поле | limited | full |
|---|---|---|
| id, number, status, title, district, created_at, version, allowed_actions, access | ✅ | ✅ |
| description, address, contact, conversation_id, parent_order_id | `null` | ✅ |
| assignee, created_by | `null` | ✅ |
| taken_at, submitted_at, completed_at, cancelled_at, updated_at, last_return_reason | `null` | ✅ |
| pending_request_kinds | `null` | ✅ (список видов запросов в `pending`) |

`limited` получает только сотрудник, который смотрит заказ в статусе `new`. Во всех остальных разрешённых случаях доступ `full`.

Реализация, обязательная к исполнению:
- `policy.access_level(user, order) -> "limited" | "full" | None` (`None` значит, что заказ невидим и API отвечает 404);
- два сериализатора: `OrderLimitedSerializer` (явный whitelist полей, остальные выдаёт как `null`) и `OrderFullSerializer`. Выбор идёт через `access_level`, одна функция `serialize_order(user, order)`;
- тест проверяет, что в ответе `limited` значения `description`, `address` и `contact` буквально равны `null`, а телефон клиента не встречается нигде в теле ответа (поиск подстрокой по JSON).

## 3.4 Выборки (selectors)

`visible_orders(user) -> QuerySet[Order]`:
- admin: `Order.objects.filter(organization=user.organization)`;
- employee: `filter(organization=...) & (Q(status="new") | Q(assignee=user))`.

Фильтры списка (`GET /orders`):
- `status`: один или несколько через запятую;
- `district_id`;
- `assignee=me`: только мои. Для admin допустим также `assignee=<id>`;
- сортировка `-created_at, -id`, курсорная пагинация.

`order_counts(user)` возвращает `{new, in_progress, review, completed, cancelled}` в пределах `visible_orders`. Один SQL-запрос с `Count(filter=Q(...))`.

Всегда `select_related("district", "contact", "assignee", "created_by")` и `prefetch_related("contact__phones")`. `pending_request_kinds` загружается `Prefetch("requests", queryset=OrderRequest.objects.filter(status="pending").only("order_id", "kind"))`. Тест с `django_assert_max_num_queries` на список из 20 заказов.

`employees_for_assign(admin)` для экрана «Назначить» возвращает активных сотрудников организации с полем `active_order_id` (аннотация подзапросом), отсортированных сначала свободные, затем по имени.

## 3.5 Сервисы и транзакции

Сигнатуры (`apps/orders/services.py`):

```python
def create_order(*, actor: User, title: str, description: str, district_id: int,
                 address: str, contact_id: int, conversation_id: int | None,
                 parent_order_id: int | None = None) -> Order
def edit_order(*, actor: User, order_id: int, version: int, **fields) -> Order
def take_order(*, actor: User, order_id: int) -> Order
def assign_order(*, actor: User, order_id: int, assignee_id: int) -> Order
def unassign_order(*, actor: User, order_id: int, reason: str) -> Order
def submit_order(*, actor: User, order_id: int, comment: str = "") -> Order
def approve_order(*, actor: User, order_id: int, comment: str = "") -> Order
def return_order(*, actor: User, order_id: int, reason: str, to_pool: bool) -> Order
def cancel_order(*, actor: User, order_id: int, reason: str) -> Order
```

**Двухуровневая структура (обязательно).** Каждый публичный сервис:
1. открывает `transaction.atomic()`;
2. блокирует заказ `_lock_order(actor, order_id)` (404 при отсутствии или невидимости);
3. вызывает внутреннюю функцию `_apply_<action>(order, actor, ..., request=None)`, которая работает с **уже заблокированным** заказом: проверяет policy, меняет поля, пишет журнал, переводит pending-запросы в `expired` (где это требуется), вызывает `emit`.

`_create_order(actor, ..., parent_order)` — такая же внутренняя функция для создания, её использует одобрение `extra_work`. `created_by` = администратор, который одобрил.

Одобрение запроса (§3.8) вызывает те же `_apply_*`, не публичные сервисы. Так нет вложенных блокировок и дублирования логики.

Шаблон `_apply_*`:
```python
policy.assert_can(actor, action, order)            # Forbidden / InvalidTransition
... специфичные проверки (с блокировкой пользователей) ...
before = order.status; prev_assignee_id = order.assignee_id
order.status = to; order.version += 1; даты
order.save(update_fields=[...])
OrderTransition.objects.create(..., request=request)
if action in EXPIRING_ACTIONS: expire_pending_requests(order, actor)
realtime.emit(org, "order.<event>", **audience_for(order, before, prev_assignee_id), data=...)
```

### take_order: точный алгоритм

```python
with transaction.atomic():
    # 1. блокируем заказ
    order = _lock_order(actor, order_id)                               # 404
    assert actor.role == employee                                      # 403 forbidden_role
    if order.status != "new": raise Conflict("order_not_available")    # 409
    # 2. блокируем строку сотрудника, чтобы сериализовать его параллельные take разных заказов
    _lock_users([actor.pk])
    if (active := active_order_id(actor)) is not None:
        raise Conflict("employee_has_active_order", meta={"active_order_id": active})
    # 3. переход
    order.status, order.assignee, order.taken_at = "in_progress", actor, now()
    order.version += 1
    try:
        with transaction.atomic():                  # savepoint
            order.save(update_fields=[...])
    except IntegrityError as e:                     # страховка: partial unique index
        raise Conflict("employee_has_active_order") from e
    transition + emit
```

- **Два сотрудника берут один заказ.** Второй ждёт блокировку заказа, затем видит `status != new` и получает 409 `order_not_available`.
- **Один сотрудник берёт два заказа одновременно.** Второй запрос ждёт блокировку строки `User` и получает 409 `employee_has_active_order`.
- **Страховка.** Если какая-то будущая ветка кода обойдёт проверки, partial unique index всё равно не пропустит второй активный заказ.

### assign_order
Тот же алгоритм, что у `take`, только сотрудника выбирает администратор:
1. `_lock_order`;
2. `assert_can(assign)`;
3. проверка статуса (`new` или `in_progress`; в `in_progress` новый исполнитель должен отличаться от текущего, иначе 422);
4. `_lock_users(sorted({assignee_id, order.assignee_id} - {None}))`, то есть блокировки по возрастанию id;
5. проверка роли и активности назначаемого (422);
6. проверка занятости (409 `employee_has_active_order`);
7. savepoint + `IntegrityError` → 409.

### edit_order
- Разрешён в `new` и `in_progress`.
- `version` из запроса ≠ `order.version` → `409 version_conflict`, в теле ошибки `meta.current_version`.
- В `changes` пишутся только реально изменённые поля. Если изменений нет, возвращается заказ без записи в журнал и без события.
- `_apply_edit(order, actor, fields, request=None)` при вызове из одобрения запроса `change` версию не проверяет: администратор одобряет, видя текущее состояние.

### create_order
- `district` должен принадлежать организации и быть `is_active`, иначе `422 validation_error` на поле `district_id`. `contact` и `conversation` — из той же организации.
- Если `conversation_id` не передан, сервер пытается взять диалог основного телефона контакта (когда он есть).
- Номер берётся из `next_value(org, "order_number")` **после** всех проверок.

## 3.6 Аудитория событий

`audience_for(order, before_status, prev_assignee_id) -> dict(to_all, to_admins, to_user_ids)`:
- если `before_status == "new"` или `order.status == "new"`: `to_all=True`, потому что заказ появляется в общем списке или пропадает из него;
- иначе `to_admins=True`, `to_user_ids = {order.assignee_id, prev_assignee_id} - {None}`.

Этого правила хватает для всех переходов, включая передачу (старый и новый исполнитель получают одно событие) и возврат в пул.

## 3.7 Ошибки домена заказов

| code | HTTP | когда |
|---|---|---|
| `not_found` | 404 | заказа нет или он невидим |
| `forbidden_role` | 403 | роль не может выполнить действие |
| `not_assignee` | 403 | submit или запрос не от исполнителя (если заказ видим) |
| `invalid_transition` | 409 | действие невозможно из текущего статуса |
| `order_not_available` | 409 | take: заказ уже не `new` |
| `employee_has_active_order` | 409 | take/assign: у сотрудника уже есть `in_progress` |
| `assignee_busy` | 409 | return to_pool=false: исполнитель занят |
| `version_conflict` | 409 | edit: устаревшая версия |
| `request_already_pending` | 409 | запрос этого вида по заказу уже ждёт решения |
| `request_not_pending` | 409 | решение по запросу уже принято |
| `request_not_applicable` | 409 | одобрение невозможно: заказ в неподходящем состоянии |
| `validation_error` | 422 | поля |

## 3.8 Запросы (раздел «Запросы» у администратора)

Сотрудник отправляет запрос по своему заказу, администратор видит все запросы в одном списке и одобряет или отклоняет.

### Виды

| kind | Название в UI | Когда можно создать (статус заказа) | Данные | Эффект одобрения |
|---|---|---|---|---|
| `extra_work` | Доп. работа / доп. проект | `in_progress`, `review` | `extra_work: {title, description}` | `_create_order(... parent_order=order)` в статусе `new`: копируются район, адрес, контакт и диалог; `result_order` = новый заказ |
| `cancel` | Отмена заказа | `in_progress`, `review` | — | `_apply_cancel(order, reason=request.comment)` |
| `change` | Изменение заказа | `in_progress` | `changes: {title?, description?, address?, district_id?}` (новые значения) | `_apply_edit(order, changes)` |
| `release` | Снять меня с заказа | `in_progress` | — | `_apply_unassign(order, reason=request.comment)` |

Каждый запрос содержит `comment` (3..1000 символов): пояснение сотрудника.

### Жизненный цикл

```text
pending ──approve (admin)──► approved
   │ ──reject (admin, reason)──► rejected
   │ ──withdraw (автор)──► withdrawn
   └──(смена исполнителя / завершение / отмена заказа)──► expired
```

### Сервисы (`apps/orders/request_services.py`)

```python
def create_request(*, actor: User, order_id: int, kind: str, comment: str,
                   changes: dict | None, extra_work: dict | None) -> OrderRequest
def approve_request(*, actor: User, request_id: int, comment: str = "") -> OrderRequest
def reject_request(*, actor: User, request_id: int, reason: str) -> OrderRequest
def withdraw_request(*, actor: User, request_id: int) -> OrderRequest
def expire_pending_requests(order: Order, actor: User) -> None   # вызывается из _apply_*
```

**create_request:**
1. `_lock_order`;
2. `assert_can_request(actor, kind, order)`: исполнитель, статус из таблицы, иначе `not_assignee` / `invalid_transition`;
3. валидация `changes` (хотя бы одно поле реально отличается; `district_id` из организации) и `extra_work` (title 3..120, description ≤ 2000);
4. в `changes` к каждому полю записывается `from` = текущее значение;
5. `create`; `IntegrityError` по `one_pending_request_per_kind` → 409 `request_already_pending`;
6. `emit("order_request.created", to_admins=True, to_user_ids=[actor.id])`.

**approve_request** (блокировки: заказ → запрос → пользователи):
1. загрузить запрос (404, если невидим), взять `order_id`;
2. `_lock_order`, затем `select_for_update` на запросе;
3. `status != pending` → 409 `request_not_pending`;
4. проверить применимость (статус заказа и то, что автор всё ещё исполнитель); иначе 409 `request_not_applicable`, запрос остаётся `pending`;
5. вызвать `_apply_*` с `request=req`. Важно: `_apply_*` сам переводит pending-запросы в `expired`, а **текущий** запрос исключается из этой операции;
6. `status=approved`, `resolved_by`, `resolved_at`, `resolution_comment`, `result_order`;
7. `emit("order_request.resolved", to_admins=True, to_user_ids=[author_id])`.

**reject_request**: `reason` обязателен (3..500), статус `rejected`, событие `order_request.resolved`.
**withdraw_request**: только автор, только `pending`, статус `withdrawn`, событие `order_request.resolved`.
**expire_pending_requests**: `status=expired`, `resolved_at=now`, `resolution_comment` = автоматическая причина; одно событие `order_request.resolved` на каждый запрос.

### Видимость и выборки (`apps/orders/request_selectors.py`)
- admin видит все запросы организации;
- employee видит только свои (`author = я`), в том числе после того, как потерял доступ к заказу. Карточка заказа внутри запроса в этом случае отдаётся в минимальном виде (`OrderRef`: id, number, title, status).
- Фильтры: `status` (по умолчанию все), `kind`, `order_id`. Сортировка `-created_at, -id`.
- `request_counts(user)` → `{pending}` для бейджа раздела «Запросы».

### Права на запросы (policy)
`request_allowed_actions(user, req)`:
- admin + `pending` → `approve`, `reject`;
- автор + `pending` → `withdraw`;
- иначе пустой список.
