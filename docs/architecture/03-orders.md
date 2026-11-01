# 03. Заказы: состояния, права, видимость, конкурентность, запросы

Связанные решения: ADR-0003, ADR-0005, ADR-0012, ADR-0014, ADR-0017.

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
   │                    │  └──────── approve (admin) ───────────────► completed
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
| `take` | `new` | `in_progress` | employee без заказов в работе | — | `assignee = actor`, `taken_at`; чужие pending `extra_order` на этот заказ → `expired` |
| `assign` | `new` | `in_progress` | admin | `assignee_id` | `assignee`, `taken_at`; pending `extra_order` → `expired` |
| `assign` (одобрение `extra_order`) | `new` | `in_progress` | admin | — | `assignee = автор`, `is_extra = true`, если у автора есть заказ в работе |
| `assign` | `in_progress` | `in_progress` | admin | `assignee_id` (≠ текущему) | смена `assignee`, `taken_at = now`; pending-запросы → `expired` |
| `unassign` | `in_progress` | `new` | admin | `reason` | `assignee = null`, `taken_at = null`, `is_extra = false`, `last_return_reason`; pending-запросы → `expired` |
| `submit` | `in_progress` | `review` | assignee | `comment?` | `submitted_at` |
| `approve` | `in_progress`, `review` | `completed` | admin | `final_amount`, `comment?` | `completed_at`; pending-запросы → `expired` |
| `return` | `review` | `in_progress` | admin | `reason`, `to_pool=false` | `last_return_reason`, `submitted_at = null` |
| `return` | `review` | `new` | admin | `reason`, `to_pool=true` | `assignee = null`, `taken_at = null`, `submitted_at = null`, `is_extra = false`, `last_return_reason`; pending-запросы → `expired` |
| `cancel` | `new`, `in_progress`, `review` | `cancelled` | admin | `reason` | `cancelled_at`; pending-запросы → `expired` |

`completed` и `cancelled` — конечные состояния. Любой другой переход → `409 invalid_transition`.

Администратор намеренно может завершить заказ прямо из `in_progress`. Это аварийный
сценарий на случай отсутствия исполнителя или незакрытого им заказа; фотоотчёт и переход
через `review` в этом сценарии не обязательны. Переход фиксируется в журнале действий.

### Почему у `return` два режима
Активным считается только заказ в статусе `in_progress`. По макету, пока заказ на проверке, исполнитель может брать следующий. Поэтому:
- `return` с `to_pool=false`, заказ дополнительный (`is_extra`) → `in_progress` у того же исполнителя без проверки занятости: разрешение уже дано;
- `return` с `to_pool=false`, заказ основной и у исполнителя нет другого **основного** заказа в работе → `in_progress` у того же исполнителя;
- `return` с `to_pool=false`, заказ основной и у исполнителя уже есть другой основной заказ в работе → `409 assignee_busy`, клиент предлагает «вернуть в общий список» или «назначить другому» (сначала `to_pool=true`, затем `assign`);
- `return` с `to_pool=true` → `new`.

### Дополнительный заказ (ADR-0017)
Обычное правило: у сотрудника не больше одного заказа в работе. Исключение даёт только администратор. Сотрудник, у которого уже есть заказ в работе, видит в общем списке у новых заказов кнопку «Запросить дополнительно» (`request_extra_order`) вместо «Взять». Администратор одобряет запрос в разделе «Запросы», и заказ назначается сотруднику с `is_extra = true`.

Инвариант в БД: не больше одного **основного** заказа в работе (`is_extra = false`). Дополнительных может быть несколько, и каждый появляется только через одобренный запрос. `take` и `assign` проверяют, что у сотрудника нет **ни одного** заказа в работе.

### Правила `assign`
- `assignee_id` должен быть активным пользователем той же организации с ролью `employee`. Иначе `422 validation_error` на поле `assignee_id`: администратор исполнителем не бывает (Q4).
- Если у назначаемого есть хотя бы один заказ `in_progress` (основной или дополнительный) → `409 employee_has_active_order` с `meta.active_order_ids`. Дать второй заказ можно только через одобрение запроса `extra_order`.
- При передаче `is_extra` сбрасывается в `false`: для нового исполнителя это основной заказ.
- При передаче (`in_progress → in_progress`) прежний исполнитель сразу теряет доступ к заказу и к чату клиента.

## 3.2 Роли и права

| Действие | admin | employee |
|---|---|---|
| Создать заказ | ✅ | ❌ |
| Редактировать | ✅ (`new`, `in_progress`) | ❌ (только через запрос `change`) |
| Список `new` | ✅ полные данные | ✅ ограниченные данные, все районы (Q2) |
| Чужой заказ не в `new` | ✅ | ❌ (404, а не 403: не раскрываем существование) |
| Свой заказ (assignee = я) | — | ✅ полные данные в любом статусе |
| `take` | ❌ `403 forbidden_role` (Q4) | ✅ если нет заказов в работе |
| `assign`, `unassign` | ✅ | ❌ |
| `submit` | ❌ | ✅ только исполнитель |
| `approve`, `return`, `cancel` | ✅ | ❌ |
| История переходов | ✅ | ✅ только своего заказа |
| Создать запрос | ❌ | ✅ по своему заказу; `extra_order` — на новый заказ, если уже есть заказ в работе (§3.8) |

«Свой заказ» означает, что `assignee` **сейчас** равен текущему пользователю. После передачи другому или снятия с заказа прежний исполнитель заказ больше не видит.

`allowed_actions(user, order, *, pending_kinds, actor_has_active) -> list[str]` вычисляется в `policy.py` и возвращается в каждом ответе с заказом. Flutter не дублирует правила, а показывает кнопки из `allowed_actions`. Возможные значения: `edit`, `take`, `assign`, `unassign`, `submit`, `approve`, `return`, `cancel`, `request_extra_order`, `request_cancel`, `request_change`, `request_release`.
- `actor_has_active` (есть ли у текущего пользователя заказ `in_progress`) вычисляется один раз на запрос. Для нового заказа сотрудник получает `take`, если свободен, и `request_extra_order`, если занят. `assign` у администратора — по статусу, занятость выбранного сотрудника проверяет сервер. `GET /me` отдаёт `active_order_ids`.
- `request_*` появляется, только если статус допускает этот вид запроса (§3.8) и у пользователя нет своего запроса этого вида в `pending` (`pending_kinds`).

## 3.3 Видимость полей

Одна схема `Order` в API и поле `access: "limited" | "full"` (ADR-0005).

| Поле | limited | full |
|---|---|---|
| id, number, status, title, district, created_at, version, allowed_actions, access | ✅ | ✅ |
| description, address, contact, conversation_id, is_extra | `null` | ✅ |
| total_amount, advance_amount | `null` | `null` для employee, значения для admin (ADR-0018) |
| employee_amount | `null` | ✅ для admin и для employee-исполнителя |
| assignee, created_by | `null` | ✅ |
| taken_at, submitted_at, completed_at, cancelled_at, updated_at, last_return_reason | `null` | ✅ |
| pending_request_kinds | ✅ только **свои** pending-запросы (например, `["extra_order"]` — «запрос отправлен») | ✅ все pending-запросы по заказу |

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

Всегда `select_related("district", "contact", "assignee", "created_by")` и `prefetch_related("contact__phones")`. `pending_request_kinds` загружается через `Prefetch("requests", queryset=OrderRequest.objects.filter(status="pending").only("order_id", "kind", "author_id"))`. Для limited-доступа сериализатор оставляет только запросы, где `author_id == user.id`. Тест с `django_assert_max_num_queries` на список из 20 заказов.

`employees_for_assign(admin)` для экрана «Назначить» возвращает активных сотрудников организации с полем `active_order_ids` (ArrayAgg подзапросом по `in_progress`, основной заказ первым), отсортированных сначала свободные, затем по имени.

`active_order_ids(user) -> list[int]` — заказы пользователя в статусе `in_progress`, основной первым. Используется в `/me`, в `meta` ошибок и в `allowed_actions`.

## 3.5 Сервисы и транзакции

Сигнатуры (`apps/orders/services.py`):

```python
def create_order(*, actor: User, title: str, description: str, district_id: int,
                 address: str, contact_id: int, conversation_id: int | None) -> Order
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

Одобрение запроса (§3.8) вызывает те же `_apply_*`, не публичные сервисы. Так нет вложенных блокировок и дублирования логики.

Шаблон `_apply_*`:
```python
policy.assert_can(actor, action, order)            # Forbidden / InvalidTransition
... специфичные проверки (с блокировкой пользователей) ...
before = order.status; prev_assignee_id = order.assignee_id
order.status = to; order.version += 1; даты
order.save(update_fields=[...])
OrderTransition.objects.create(..., request=request)
if action in EXPIRING_ACTIONS: expire_pending_requests(order, actor, exclude_request_id=request.id if request else None)
realtime.emit(org, "order.<event>", **audience_for(order, before, prev_assignee_id), data=...)
```

`EXPIRING_ACTIONS` = `take`, `assign`, `unassign`, `approve`, `cancel`, а также `return` с `to_pool=true`. Это все переходы, после которых меняется исполнитель, заказ уходит из `new` или попадает в конечный статус.

### take_order: точный алгоритм

```python
with transaction.atomic():
    # 1. блокируем заказ
    order = _lock_order(actor, order_id)                               # 404
    assert actor.role == employee                                      # 403 forbidden_role
    if order.status != "new": raise Conflict("order_not_available")    # 409
    # 2. блокируем строку сотрудника, чтобы сериализовать его параллельные take разных заказов
    _lock_users([actor.pk])
    if active := active_order_ids(actor):              # любой in_progress, включая дополнительные
        raise Conflict("employee_has_active_order", meta={"active_order_ids": active})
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
- **Страховка.** Если какая-то будущая ветка кода обойдёт проверки, partial unique index всё равно не пропустит второй **основной** заказ.

### assign_order
Тот же алгоритм, что у `take`, только сотрудника выбирает администратор:
1. `_lock_order`;
2. `assert_can(assign)`;
3. проверка статуса (`new` или `in_progress`; в `in_progress` новый исполнитель должен отличаться от текущего, иначе 422);
4. `_lock_users(sorted({assignee_id, order.assignee_id} - {None}))`, то есть блокировки по возрастанию id;
5. проверка роли и активности назначаемого (422);
6. проверка занятости: у назначаемого не должно быть ни одного заказа `in_progress` (409 `employee_has_active_order`);
7. `is_extra = False`; savepoint + `IntegrityError` → 409.

Внутренняя `_apply_assign(order, actor, assignee, *, request=None, as_extra=False)` используется и прямым `assign`, и одобрением `extra_order`. Шаг 6 выполняется только при `as_extra=False`.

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
| `employee_has_active_order` | 409 | take/assign: у сотрудника уже есть `in_progress` (`meta.active_order_ids`) |
| `assignee_busy` | 409 | return to_pool=false основного заказа: у исполнителя другой основной заказ в работе |
| `version_conflict` | 409 | edit: устаревшая версия |
| `request_already_pending` | 409 | у пользователя уже есть запрос этого вида по заказу в ожидании |
| `request_not_pending` | 409 | решение по запросу уже принято |
| `request_not_applicable` | 409 | одобрение невозможно: заказ в неподходящем состоянии |
| `validation_error` | 422 | поля |

## 3.8 Запросы (раздел «Запросы» у администратора)

Сотрудник отправляет запрос по своему заказу (или, для `extra_order`, на новый заказ из общего списка). Администратор видит все запросы в одном списке и одобряет или отклоняет.

### Виды

| kind | Название в UI | Кто и когда может создать | Данные | Эффект одобрения |
|---|---|---|---|---|
| `extra_order` | Дополнительный заказ («доп. проект») | сотрудник, у которого есть заказ `in_progress`; целевой заказ в статусе `new` | — | `_apply_assign(order, admin, author, request=req, as_extra=author_has_active)` → заказ у автора в работе; `is_extra = true`, если у автора есть другой заказ в работе, иначе заказ становится основным |
| `cancel` | Отмена заказа | исполнитель; заказ `in_progress`, `review` | — | `_apply_cancel(order, reason=request.comment)` |
| `change` | Изменение заказа | исполнитель; заказ `in_progress` | `changes: {title?, description?, address?, district_id?}` (новые значения) | `_apply_edit(order, changes)` |
| `release` | Снять меня с заказа | исполнитель; заказ `in_progress` | — | `_apply_unassign(order, reason=request.comment)` |

Каждый запрос содержит `comment` (3..1000 символов): пояснение сотрудника.

### Жизненный цикл

```text
pending ──approve (admin)──► approved
   │ ──reject (admin, reason)──► rejected
   │ ──withdraw (автор)──► withdrawn
   └──(заказ ушёл из new / сменился исполнитель / заказ завершён или отменён)──► expired
```

### Сервисы (`apps/orders/request_services.py`)

```python
def create_request(*, actor: User, order_id: int, kind: str, comment: str,
                   changes: dict | None) -> OrderRequest
def approve_request(*, actor: User, request_id: int, comment: str = "") -> OrderRequest
def reject_request(*, actor: User, request_id: int, reason: str) -> OrderRequest
def withdraw_request(*, actor: User, request_id: int) -> OrderRequest
def expire_pending_requests(order: Order, actor: User, exclude_request_id: int | None = None) -> None  # из _apply_*
```

**create_request:**
1. `_lock_order`;
2. `assert_can_request(actor, kind, order)` по таблице видов:
   - `extra_order`: actor — employee; заказ `new` (иначе `invalid_transition`); у actor есть заказ `in_progress` (иначе 409 `invalid_transition` с `detail` «Свободный сотрудник берёт заказ сам»). Перед проверкой — блокировка строки actor (`_lock_users`);
   - остальные: actor — исполнитель (`not_assignee`), статус из таблицы (`invalid_transition`);
3. валидация `changes` для `change` (хотя бы одно поле реально отличается; `district_id` — активный район организации);
4. в `changes` к каждому полю записывается `from` = текущее значение;
5. `create` в savepoint; `IntegrityError` по `one_pending_request_per_kind` → 409 `request_already_pending`;
6. `emit("order_request.created", to_admins=True, to_user_ids=[actor.id])`.

**approve_request** (блокировки: заказ → запрос → пользователи):
1. загрузить запрос (404, если невидим), взять `order_id`;
2. `_lock_order`, затем `select_for_update` на запросе;
3. `status != pending` → 409 `request_not_pending`;
4. `_lock_users([author_id])` и проверка применимости, иначе 409 `request_not_applicable` (запрос остаётся `pending`):
   - `extra_order`: заказ всё ещё `new`, автор активен и имеет роль employee;
   - остальные: автор всё ещё исполнитель, статус заказа допускает эффект;
5. вызвать `_apply_*` с `request=req`. `_apply_*` сам переводит остальные pending-запросы заказа в `expired`: например, одобрение `extra_order` одному сотруднику закрывает такие же запросы других сотрудников. Текущий запрос исключается через `exclude_request_id`;
6. `status=approved`, `resolved_by`, `resolved_at`, `resolution_comment`;
7. `emit("order_request.resolved", to_admins=True, to_user_ids=[author_id])`.

**reject_request**: `reason` обязателен (3..500), статус `rejected`, событие `order_request.resolved`.
**withdraw_request**: только автор, только `pending`, статус `withdrawn`, событие `order_request.resolved`.
**expire_pending_requests**: `status=expired`, `resolved_at=now`, `resolution_comment` = автоматическая причина; одно событие `order_request.resolved` на каждый запрос.

### Видимость и выборки (`apps/orders/request_selectors.py`)
- admin видит все запросы организации;
- employee видит только свои (`author = я`), в том числе после того, как потерял доступ к заказу. Заказ внутри запроса всегда отдаётся в минимальном виде (`OrderRef`: id, number, title, status). В нём нет адреса и телефона, поэтому это безопасно и для `extra_order` на чужой новый заказ.
- Фильтры: `status` (по умолчанию все), `kind`, `order_id`. Сортировка `-created_at, -id`.
- `request_counts(user)` → `{pending}` для бейджа раздела «Запросы».

### Права на запросы (policy)
`request_allowed_actions(user, req)`:
- admin + `pending` → `approve`, `reject`;
- автор + `pending` → `withdraw`;
- иначе пустой список.
