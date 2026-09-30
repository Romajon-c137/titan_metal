# 07. Интеграция WhatsApp через Green API

Фазы 5–7. Перед началом нужно получить исходники Node-прототипа (`server/`): его поведение — эталон функционального паритета.

## 7.1 Инстансы и окружения

| Окружение | Инстанс Green API | Куда смотрит webhook |
|---|---|---|
| Рабочий (сейчас) | существующий, обслуживает Node-прототип | Node-сервер, **не трогать до переключения** |
| Разработка | **отдельный тестовый инстанс** | туннель `cloudflared` → локальный Django |
| Prod (новый) | рабочий инстанс после переключения | `https://<домен>/api/v1/integrations/green-api/<slug>/webhook` |

Ограничение Green API: на одном инстансе нельзя одновременно использовать webhook и `ReceiveNotification`. Поэтому в разработке нужен второй инстанс, а не «параллельное чтение» рабочего.

## 7.2 Приём webhook

`POST /api/v1/integrations/green-api/{webhook_slug}/webhook`, аутентификация и CSRF отключены, JWT не требуется.

Алгоритм view (должен укладываться в < 100 мс):
1. Найти `WhatsAppInstance` по `webhook_slug` и `is_active`, иначе 404.
2. Проверить токен: заголовок `Authorization` сравнить через `hmac.compare_digest` с `GREEN_API_WEBHOOK_TOKEN__<id_instance>`. Принимать форматы `Bearer <token>` и `<token>`. Точный формат исполнитель сверяет с документацией `SetSettings.webhookUrlToken` и фиксирует тестом. Неверный токен → 401, в лог пишется предупреждение (без значения токена).
3. Проверить `body.instanceData.idInstance == instance.id_instance`, иначе 400.
4. Вычислить `dedupe_key`:
   - есть `idMessage`: `sha256(typeWebhook + ":" + idMessage + ":" + (status or ""))`;
   - иначе `sha256(canonical_json(body))`.
5. `InboundWebhook.objects.create(...)`; `IntegrityError` по уникальности означает повтор: ответить 200 и ничего не делать.
6. `transaction.on_commit(lambda: process_inbound_webhook.delay(id))`.
7. Ответить `200 {}`.

Поздние или пропущенные задачи подбирает beat-задача `whatsapp.requeue_stuck` раз в минуту: `status=pending` и `received_at < now - 2 мин`.

## 7.3 Обработка (Celery `process_inbound_webhook`)
- `select_for_update(skip_locked=True)` по `InboundWebhook`. Если строка заблокирована или статус уже не `pending`, задача выходит.
- Диспетчер по `typeWebhook` → функция-обработчик в `apps/whatsapp/handlers/`:
  - `incomingMessageReceived` → upsert Conversation (по `senderData.chatId`), upsert Contact/ContactPhone для приватного чата, создать `Message(direction=in)` (идемпотентно по `provider_message_id`), для медиа создать `Attachment(state=pending)` и поставить задачу `download_media`;
  - `outgoingMessageReceived` / `outgoingAPIMessageReceived` → сообщение, отправленное с телефона или через API: upsert по `provider_message_id`. Если сообщение уже создано нами при отправке, дубль не создаётся;
  - `outgoingMessageStatus` → обновить статус **только вперёд** по рангу;
  - `editedMessage` / `deletedMessage` (формат сверить с документацией) → `edited_at`/`deleted_at`, `text`;
  - `stateInstanceChanged` → `WhatsAppInstance.state`;
  - неизвестный тип → `status=ignored`.
- Каждый обработчик — одна транзакция и `realtime.emit(...)` для `conversation.updated`/`message.*`.
- Ошибка → `attempts += 1`, `last_error`, повтор с экспоненциальной задержкой (5 попыток), затем `failed` и алерт в лог уровня ERROR.

## 7.4 Отправка сообщений
`POST /api/v1/conversations/{id}/messages` с `Idempotency-Key` и `client_message_id` в теле.
1. В транзакции создаётся `Message(direction=out, status=pending, client_message_id)`. Повтор с тем же `client_message_id` возвращает существующее сообщение.
2. `on_commit` → `send_message.delay(message_id)`.
3. Задача: `status=sending` → `httpx.post(..., timeout=(5, 20))`:
   - успех → `provider_message_id`, `status=sent`;
   - ошибка соединения **до** отправки запроса (`ConnectError`) → повтор (до 3 раз);
   - HTTP 4xx → `failed` с причиной, без повтора;
   - таймаут чтения, 5xx или обрыв после отправки → `status=unknown`. **Автоматически не повторять**, иначе клиент может получить дубль в WhatsApp. UI показывает «статус неизвестен» с ручной кнопкой «Отправить ещё раз», которая создаёт новый `client_message_id`. Сообщение может перейти в `sent`, если позже придёт webhook `outgoingAPIMessageReceived` с совпадающим текстом и чатом в окне 2 минут (сопоставление в обработчике).
4. Каждая смена статуса → `message.updated`.

Клиент Green API — `apps/whatsapp/client.py` с классом `GreenApiClient(instance)`: методы `send_message`, `send_file_by_upload`, `send_location`, `read_chat`, `edit_message`, `delete_message`, `send_typing`, `get_chats`, `get_chat_history`, `get_state_instance`, `set_settings`. Токен в URL (`/waInstance{id}/{method}/{token}`) нельзя писать в логи: логирующий хук httpx маскирует путь.

## 7.5 Медиа
- Входящие: задача `download_media(attachment_id)` скачивает `provider_url` потоково (лимит 25 МБ, `Content-Length` проверяется заранее) в S3 с ключом `org/{org}/att/{yyyy}/{mm}/{attachment_id}/{safe_name}`, затем `state=stored`. Ссылки Green API живут около 15 дней, поэтому скачиваем сразу.
- Выдача клиенту: `GET /api/v1/attachments/{id}/url` → pre-signed URL S3 на 10 минут, после проверки доступа к диалогу.
- Исходящие: клиент загружает файл `multipart` на `POST /api/v1/uploads` (лимит 25 МБ, whitelist mime) → S3 → `upload_id`; сообщение ссылается на `upload_id`; worker отправляет через `sendFileByUpload`. Голосовые перекодируются в OGG/Opus через FFmpeg в worker (FFmpeg есть в образе worker).

## 7.6 Синхронизация истории
- `getChats` по кнопке администратора и раз в 6 часов (beat).
- `getChatHistory` при первом открытии диалога (последние 100). Более ранние сообщения берутся из нашей БД. `history_synced_at` не даёт повторять запрос чаще раза в 10 минут.

## 7.7 Доступ к диалогам (ADR-0015, ответ Q3)

`conversations/policy.py::can_access_conversation(user, conversation)`:
- admin → да (все диалоги организации);
- employee → да, только если существует `Order(conversation=conversation, assignee=user, status="in_progress")`.

`visible_conversations(user)`:
- admin → все;
- employee → `Conversation.objects.filter(orders__assignee=user, orders__status="in_progress").distinct()`. Обычно один диалог; с одобренными дополнительными заказами (ADR-0017) — по одному на каждый заказ в работе.

Правило действует для всего: списка, истории, отправки, вложений (pre-signed URL), `read`, `typing`. При потере доступа (submit, передача, снятие) сервер шлёт бывшему исполнителю `conversation.access_revoked {conversation_id}`, и клиент закрывает экран чата.

Поле `Order.conversation` заполняется при создании заказа (§3.5 03-orders). Если у контакта ещё нет диалога, сотрудник видит кнопку «Написать клиенту». Сервер создаёт `Conversation` по основному телефону контакта и привязывает её к заказу (эндпоинт фазы 6).

## 7.8 Отправка кодов входа (с фазы 1)
Минимальный `GreenApiClient.send_message` реализуется в фазе 1 (T-1.4) для кодов входа (05-auth §5.3). Отправка через API не зависит от настроек webhook и безопасна для рабочего инстанса. Фаза 5 расширяет тот же клиент.

## 7.9 Переключение с Node-прототипа (фаза 8)
1. Паритет проверяется по чек-листу функций Node (составить из `server/` в задаче T-8.1).
2. Импорт истории из БД Node (скрипт `import_from_node`), если в ней есть данные, которых нет в Green API.
3. В согласованное окно: `SetSettings` рабочего инстанса → новый webhook URL + `webhookUrlToken`, ожидание применения (до 5 минут), контроль по `stateInstanceChanged` и первым входящим сообщениям.
4. План отката: вернуть прежний `webhookUrl`. Сообщения, пришедшие за окно, догружаются через `getChatHistory`.
