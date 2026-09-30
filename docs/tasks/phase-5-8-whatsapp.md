# Фазы 5–8 — WhatsApp, чаты, медиа, переключение

Задачи здесь крупнее, чем в фазах 0–3. **Перед началом каждой фазы архитектор разбивает её на подзадачи уровня T-2.x** и выпускает версию контракта (`openapi.yaml` 1.1 с чатами). Нужные входные данные:
- исходники Node-прототипа (`server/`) для чек-листа паритета;
- тестовый инстанс Green API (отдельный от рабочего);
- ~~ответ на Q3~~ — получен: ADR-0015.

Читать: 07-whatsapp целиком, `references/green-api.md`, ADR-0008, ADR-0009.

---

## Фаза 5 — Приём входящих

| Задача | Суть | Критерий приёмки |
|---|---|---|
| T-5.1 | Модель `WhatsAppInstance`; расширить `GreenApiClient` из T-1.4 методами `get_state_instance`, `set_settings` и остальными из 07 §7.4 | тесты на respx; токен не встречается в захваченных логах |
| T-5.2 | `InboundWebhook` + эндпоинт webhook по 07 §7.2 | повтор тела → одна запись; неверный токен → 401; ответ < 100 мс (без Celery) |
| T-5.3 | Celery `process_inbound_webhook` + диспетчер + обработчики `incomingMessageReceived`, `outgoing*`, `outgoingMessageStatus`, `stateInstanceChanged` (модели Conversation/Message создаются здесь, API — в фазе 6) | фикстуры реальных payload из документации Green API в `apps/whatsapp/tests/payloads/*.json`; статусы только растут; идемпотентность повторной обработки |
| T-5.4 | Beat `requeue_stuck`, `purge_webhooks` (30 дней) | тесты |
| T-5.5 | Инструкция `docs/runbooks/dev-webhook-tunnel.md`: cloudflared → локальный Django, настройка тестового инстанса | человек по инструкции получает входящее сообщение в локальную БД |

## Фаза 6 — Чаты

| Задача | Суть |
|---|---|
| T-6.0 | Архитектор: контракт `/conversations`, `/conversations/{id}/messages`, send, read, edit, delete, typing, «Написать клиенту» |
| T-6.1 | FK `Order.conversation` (миграция из `conversation_id`), policy доступа к диалогам по 07-whatsapp §7.7 (ADR-0015), событие `conversation.access_revoked` при submit/assign/unassign/cancel |
| T-6.2 | Список и история диалогов, курсор по `provider_timestamp, id`, `getChatHistory` при первом открытии |
| T-6.3 | Отправка текста по 07 §7.4 (client_message_id, статусы, `unknown`, сопоставление эха) |
| T-6.4 | readChat, editMessage (15 мин), deleteMessage, sendTyping (rate limit), archive |
| T-6.5 | События `conversation.updated`, `message.*` в realtime |

## Фаза 7 — Медиа

| Задача | Суть |
|---|---|
| T-7.1 | S3 storage, `download_media` для входящих, pre-signed URL |
| T-7.2 | `POST /uploads`, отправка файлов через `sendFileByUpload`, whitelist mime, лимит 25 МБ |
| T-7.3 | Голосовые: FFmpeg → OGG/Opus в worker, `duration_ms` |
| T-7.4 | Геолокация (`sendLocation`), контакты, реакции/опросы — только отображение |

## Фаза 8 — Переключение с Node

| Задача | Суть |
|---|---|
| T-8.1 | Чек-лист паритета из кода `server/` (каждая функция → задача или «не переносим») |
| T-8.2 | Скрипт импорта истории из хранилища Node (если оно есть) |
| T-8.3 | Runbook переключения и отката по 07 §7.9, репетиция на тестовом инстансе |
| T-8.4 | Переключение в согласованное окно, наблюдение 48 ч, остановка Node |
