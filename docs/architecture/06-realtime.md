# 06. Realtime: события, курсор, WebSocket

## 6.1 Принципы
1. **Тонкие события.** Событие сообщает только, *что* изменилось (`order_id`, `status`, `version`). Данные клиент получает через REST, где работают права и видимость полей. Так ни одно событие не раскроет адрес или телефон тому, кому их видеть нельзя, и не придётся дублировать сериализацию по ролям.
2. **Сначала сохраняем, потом доставляем (transactional outbox).** Событие записывается в таблицу `Event` в той же транзакции, что и бизнес-изменение. Рассылка в WebSocket идёт через `transaction.on_commit`. Событие не может уйти без коммита, а коммит не может остаться без события.
3. **Монотонный курсор `seq` в пределах организации.** Счётчик блокируется до commit, поэтому события видны в порядке `seq` без «дыр, которые заполнятся позже». Клиент хранит последний обработанный `seq` и после разрыва догружает пропущенное.
4. **Доставка «как минимум один раз».** Клиент дедуплицирует по `seq` и обрабатывает события идемпотентно: получил событие и перезапросил заказ.

## 6.2 Формат события

```json
{
  "seq": 1842,
  "type": "order.taken",
  "occurred_at": "2026-09-30T10:15:00Z",
  "data": { "order_id": 51, "status": "in_progress", "version": 3 }
}
```

Типы фазы 3:

| type | data | аудитория |
|---|---|---|
| `order.created` | order_id, status, version | все |
| `order.updated` | order_id, status, version | см. 03-orders §3.6 |
| `order.taken` | order_id, status, version | все |
| `order.submitted` | order_id, status, version | admins + assignee |
| `order.approved` | order_id, status, version | admins + assignee |
| `order.returned` | order_id, status, version | to_pool: все; иначе admins + assignee |
| `order.cancelled` | order_id, status, version | из `new`: все; иначе admins + assignee |
| `order.assigned` | order_id, status, version | из `new`: все; передача: admins + старый и новый исполнитель |
| `order.unassigned` | order_id, status, version | все (заказ вернулся в `new`) |
| `order_request.created` | request_id, order_id, kind, status | admins + автор |
| `order_request.resolved` | request_id, order_id, kind, status | admins + автор |

Аудитория событий `order.*` вычисляется одной функцией `audience_for` (03-orders §3.6).

Фаза 6 (чаты): `conversation.updated` {conversation_id}, `message.created` {conversation_id, message_id}, `message.updated` {conversation_id, message_id, status}, `conversation.access_revoked` {conversation_id} (только бывшему исполнителю, 07-whatsapp §7.7).
Служебные сообщения WS: `hello` {last_seq}, `resync_required`, `ping`/`pong`.

## 6.3 API сервиса событий

`apps/realtime/services.py`:
```python
def emit(*, organization_id: int, type: str, data: dict,
         to_all: bool = False, to_admins: bool = False,
         to_user_ids: Iterable[int] = ()) -> Event
```
- Должен вызываться внутри `transaction.atomic()` (проверка через `connection.in_atomic_block`, иначе `RuntimeError`).
- Берёт `seq = next_value(org, "event_seq")` и создаёт `Event`.
- Регистрирует `transaction.on_commit(lambda: broadcast(event))`.
- `broadcast` вызывает `async_to_sync(channel_layer.group_send)` для групп:
  - `to_all` → `org.{org_id}.all`
  - `to_admins` → `org.{org_id}.admins`
  - каждый id из `to_user_ids` → `user.{user_id}` (дубликаты убираются; если пользователь входит и в группу admins, он получит событие дважды — клиент отбрасывает дубль по `seq`)
- Ошибка broadcast (Redis недоступен) логируется и **не** роняет запрос: клиент догрузит событие по курсору.

Видимость события для пользователя (используется при replay):
```python
Q(to_all=True) | Q(to_user_ids__contains=[user.id]) | (Q(to_admins=True) if user.role == "admin" else Q(pk__in=[]))
```

## 6.4 Подключение WebSocket

1. Клиент: `POST /api/v1/realtime/ticket` → `{ticket, expires_at, ws_url}`. Тикет — случайная строка на 32 байта, хранится в Redis 30 с (`ws_ticket:{ticket}` → user_id), одноразовый (`GETDEL`).
   *Зачем тикет:* JWT в query string попадает в логи прокси, а заголовки в WebSocket из браузера передать нельзя.
2. Клиент: `wss://host/ws/v1/events?ticket=...&after=<last_seq>`.
3. Consumer (`AsyncJsonWebsocketConsumer`):
   - проверяет тикет; при ошибке закрывает соединение с кодом `4401`;
   - загружает пользователя, проверяет `is_active` и организацию, иначе `4403`;
   - подписывается на группы `org.{id}.all`, `user.{id}` и, для admin, `org.{id}.admins`;
   - **после подписки** отправляет пропущенные события с `seq > after` по правилу видимости, не больше 500 штук. Если пропущено больше или `after` старше самого старого хранимого события, отправляет `{"type":"resync_required"}`. Порядок «подписка, потом replay» не теряет события: дубли возможны, клиент их отбрасывает;
   - отправляет `{"type":"hello","last_seq": N}`.
4. Keepalive: сервер шлёт `ping` каждые 25 с, клиент отвечает `pong`. Без ответа 60 с соединение закрывается.
5. Деактивация пользователя: сервис деактивации шлёт в `user.{id}` служебное сообщение `force_close`, и consumer закрывает соединение с кодом `4403`.

## 6.5 REST-восстановление
`GET /api/v1/events?after=<seq>&limit=200` → `{events: [...], last_seq, has_more, resync_required}`. Используется, когда WebSocket недоступен (фон на iOS), и в тестах.

## 6.6 Поведение клиента (контракт для Flutter)
- При старте: REST-запрос нужных списков, затем подключение WS с `after = last_seq` из ответа `/events` или из `hello`.
- На `order.*` клиент перезапрашивает `GET /orders/{id}`. 404 означает, что заказ больше невидим, и его нужно удалить из локального кэша.
- На `resync_required` клиент полностью перезапрашивает открытые списки.
- `seq <= last_processed` игнорируется.

## 6.7 Хранение
Beat-задача `realtime.purge_events` раз в сутки удаляет `Event` старше 7 дней.
