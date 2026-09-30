# Фаза 3 — Realtime

Во всех задачах читать **06-realtime целиком** и ADR-0006.

---

## T-3.1 ASGI и channel layer
**Зависит от:** T-2.13

**Сделать:**
1. `config/asgi.py`: `ProtocolTypeRouter` — `http` → Django ASGI app, `websocket` → `AllowedHostsOriginValidator(URLRouter([path("ws/v1/events", EventsConsumer.as_asgi())]))`. Аутентификация идёт по тикету внутри consumer, `AuthMiddlewareStack` не нужен.
2. `CHANNEL_LAYERS`: `channels_redis.core.RedisChannelLayer` с `CHANNEL_LAYER_URL`; в test — `InMemoryChannelLayer`.
3. Проверить, что uvicorn в compose обслуживает WS.

**Критерии приёмки:** пустой consumer принимает соединение в dev (`websocat` или тест `WebsocketCommunicator`).

---

## T-3.2 Broadcast после commit
**Зависит от:** T-3.1

**Сделать:** заменить заглушку `broadcast(event_id)` из T-1.3: загрузить событие, вызвать `group_send` для групп из 06-realtime §6.3 с сообщением `{"type": "event.forward", "event": <сериализованное событие>}`. Любое исключение логировать (ERROR) и не пробрасывать. Имена групп — функции `group_all(org_id)`, `group_admins(org_id)`, `group_user(user_id)` в `apps/realtime/groups.py`.

**Тесты:** мок channel layer: `order.submitted` уходит в группы admins и user, а не all; ошибка Redis не роняет сервис заказа.

---

## T-3.3 Тикеты
**Зависит от:** T-3.1

**Сделать:** `POST /api/v1/realtime/ticket` → `secrets.token_urlsafe(32)`, Redis `SET ws_ticket:{t} {user_id} EX 30 NX`; ответ по контракту, `ws_url` строится из `PUBLIC_BASE_URL` (http→ws, https→wss). `consume_ticket(ticket) -> user_id | None` через `GETDEL`.

**Тесты:** тикет одноразовый; истёкший (freezegun не работает с Redis TTL — использовать `EX 1` в тестовых настройках или мок) → None.

---

## T-3.4 WebSocket consumer и replay
**Зависит от:** T-3.2, T-3.3

**Сделать:** `apps/realtime/consumers.py::EventsConsumer(AsyncJsonWebsocketConsumer)` строго по 06-realtime §6.4:
1. `connect`: разобрать `ticket` и `after` из query string; тикет → пользователь (`database_sync_to_async`); иначе `close(4401)`; неактивный или без организации → `close(4403)`.
2. `accept`, подписка на группы, **затем** replay `visible_events(user, after, limit=500)`; если `after < min_retained_seq - 1` или событий больше 500 → `resync_required`; затем `hello {last_seq}`.
3. `event_forward` handler: отправить клиенту `event`.
4. `force_close` handler → `close(4403)`.
5. Ping каждые 25 с (фоновая asyncio-задача, отменяется в `disconnect`); если нет `pong` 60 с — закрыть соединение.
6. `disconnect`: отписка от групп.

**Тесты** (`WebsocketCommunicator`, `transaction=True`): неверный или повторный тикет → 4401; replay отдаёт только видимые события в порядке `seq`; `resync_required`; live-событие приходит после `take` другим пользователем; employee не получает `order.submitted` чужого заказа.

---

## T-3.5 REST /events
**Зависит от:** T-3.4

**Сделать:** `GET /api/v1/events?after=&limit=` по контракту: `last_seq` — максимальный `seq` в выдаче (или `after`, если выдача пустая), `has_more`, `resync_required` по тем же правилам, что в WS.

**Тесты:** аудитория, пагинация по `after`, `resync_required`.

---

## T-3.6 Очистка и деактивация
**Зависит от:** T-3.5

**Сделать:**
1. Beat `realtime.purge_events` раз в сутки: удалить события старше 7 дней.
2. `accounts.services.deactivate_user(actor, user_id)`: `is_active=False`, `token_version += 1`, `group_send(user.{id}, {"type": "force.close"})` после commit. Вызывается из Django admin.

**Критерии приёмки фазы:** два эмулятора или два WS-клиента в тесте: создание заказа администратором за < 1 с появляется у обоих сотрудников; после `take` одним — у второго событие `order.taken`.
