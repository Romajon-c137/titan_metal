# Целевая архитектура Custom Messenger CRM

## Основной принцип

Flutter и будущий Next.js клиент общаются только с Django API. Green API доступен исключительно backend. PostgreSQL является источником истины для CRM, переписок, заказов и прав доступа.

```text
Flutter / Next.js
       │ HTTPS + WebSocket
       ▼
Django + DRF + Channels
       │
       ├── PostgreSQL
       ├── Redis
       ├── Celery workers
       ├── S3-compatible media storage
       └── Green API
```

## Backend

Новый backend создаётся в каталоге `backend/`. Текущий `server/` на Node.js используется как временный эталон уже реализованного поведения чатов. После достижения функционального паритета он удаляется отдельным этапом.

Рекомендуемый стек:

- Python 3.13, Django 5.x, Django REST Framework.
- PostgreSQL для основных данных.
- Django Channels и Redis для realtime.
- Celery и Redis для фоновых задач и повторов интеграции.
- S3-совместимое хранилище для изображений, документов и голосовых.
- OpenAPI как единый контракт Flutter и Next.js.
- Docker Compose для локального окружения.

Модули Django:

- `accounts`: компания, сотрудник, роль, устройство, сессия.
- `whatsapp`: инстанс Green API, webhook/poller, нормализация событий.
- `conversations`: чат, сообщение, вложение, статус доставки, прочтение.
- `contacts`: клиент, телефоны, связь с WhatsApp chat ID.
- `orders`: заказ, район, исполнитель, статус и история переходов.
- `notifications`: WebSocket-события и позднее FCM/APNs.
- `audit`: действия сотрудников и интеграций.

## Модель заказов

`Order`:

- `id`, публичный номер;
- `organization_id`;
- `title`, `description`;
- `contact_id`, `conversation_id`;
- `district_id`, `address`;
- `status`: `new | in_progress | review | completed | cancelled`;
- `assignee_id`;
- `created_by_id`;
- `version` для защиты от конфликтующих изменений;
- даты создания, принятия, отправки на проверку и завершения.

`OrderTransition` хранит каждую смену статуса, автора, комментарий и время. Возврат с проверки обязательно содержит причину.

Правила доступа:

- Администратор создаёт заказ и видит все его данные на любом этапе.
- Сотрудник видит список новых заказов с названием и районом.
- Сотрудник не видит чужие заказы в работе.
- После принятия сотрудник видит полные данные только своего заказа.
- У сотрудника может быть только один активный заказ.
- Одновременно принять заказ может только один сотрудник.

Принятие выполняется в транзакции PostgreSQL через `select_for_update()`. Backend повторно проверяет статус заказа и отсутствие другого активного заказа у сотрудника. Это правило нельзя реализовывать только в интерфейсе.

## API первой вертикали заказов

```text
POST   /api/v1/auth/login
POST   /api/v1/auth/refresh
POST   /api/v1/auth/logout

GET    /api/v1/districts
GET    /api/v1/contacts?query=
GET    /api/v1/conversations?query=

GET    /api/v1/orders?status=&district=
POST   /api/v1/orders
GET    /api/v1/orders/{id}
POST   /api/v1/orders/{id}/take
POST   /api/v1/orders/{id}/submit
POST   /api/v1/orders/{id}/approve
POST   /api/v1/orders/{id}/return
```

Для изменяющих запросов клиент передаёт `Idempotency-Key`. Сервер возвращает `409 Conflict`, если заказ уже взят, версия устарела или у сотрудника есть активный заказ.

WebSocket:

```text
wss://host/ws/v1/events
```

События: `order.created`, `order.taken`, `order.submitted`, `order.approved`, `order.returned`, а также события чатов и сообщений. Каждое событие содержит монотонный курсор, чтобы клиент мог восстановиться после разрыва.

## Flutter

Рекомендуемая структура:

```text
lib/
  app/                 навигация, запуск, окружение
  core/                API, auth, realtime, storage, errors
  design_system/       цвета, типографика, кнопки, карточки
  features/
    auth/
    chat/
    contacts/
    orders/
      data/
      domain/
      presentation/
```

Для состояния подходит Riverpod. Навигация — go_router. Сеть — Dio с обновлением access token, idempotency key и единым преобразованием ошибок. Кэш — Drift; секреты сессии остаются во Flutter Secure Storage.

Backend остаётся источником истины. Flutter может оптимистично показать действие, но всегда принимает окончательный статус из API/WebSocket. Для офлайн-режима сохраняется очередь безопасных операций; отправка WhatsApp-сообщения не повторяется автоматически после неопределённого сетевого результата.

Экран создания заказа реализуется как отдельный route. После создания репозиторий обновляет локальный список, а событие `order.created` синхронизирует остальные телефоны.

## Этапы реализации

1. Зафиксировать OpenAPI для авторизации, справочника районов и заказов.
2. Создать Django проект, PostgreSQL, Redis и базовые модели.
3. Реализовать правила переходов заказа и тесты конкурентного принятия.
4. Подключить Flutter OrdersRepository, Riverpod и экраны из макета.
5. Добавить Channels и синхронизацию нескольких сотрудников.
6. Перенести чаты с Node.js на Django по одному сценарию за раз.
7. После функционального паритета отключить старый сервер.

## Границы параллельной работы

Рабочий поток Claude: `backend/`, OpenAPI и backend-тесты заказов.

Рабочий поток Codex: `mobile/`, макеты, Flutter design system и интеграция с утверждённым OpenAPI.

Claude не меняет `mobile/` и визуальные макеты без отдельного согласования. Codex не меняет модели и API-контракт backend без синхронизации OpenAPI.
