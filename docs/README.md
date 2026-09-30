# Документация Custom Messenger CRM — backend

Это единственный источник правды для реализации backend. Если код расходится с этими документами — неправ код, либо сначала меняется документ (через ADR), потом код.

## Порядок чтения для исполнителя

1. [`../CLAUDE.md`](../CLAUDE.md) — правила работы в репозитории (обязательно).
2. [`architecture/01-system.md`](architecture/01-system.md) — система целиком, стек, структура репозитория, слои кода.
3. [`architecture/02-domain-model.md`](architecture/02-domain-model.md) — все таблицы, поля, ограничения, индексы.
4. [`architecture/03-orders.md`](architecture/03-orders.md) — машина состояний заказа, права, видимость, конкурентность.
5. [`architecture/04-api-conventions.md`](architecture/04-api-conventions.md) — ошибки, пагинация, идемпотентность, версии.
6. [`architecture/05-auth.md`](architecture/05-auth.md) — вход, токены, устройства, роли.
7. [`architecture/06-realtime.md`](architecture/06-realtime.md) — события, курсор, WebSocket, восстановление.
8. [`architecture/07-whatsapp.md`](architecture/07-whatsapp.md) — Green API: webhook, отправка, медиа.
9. [`architecture/08-infrastructure.md`](architecture/08-infrastructure.md) — Docker, настройки, окружения, деплой, бэкапы.
10. [`architecture/09-testing.md`](architecture/09-testing.md) — стратегия тестов и обязательные сценарии.
11. [`../contracts/openapi.yaml`](../contracts/openapi.yaml) — API-контракт (Flutter/Next.js генерируют клиентов из него).
12. [`adr/`](adr/) — принятые решения и их причины.
13. [`tasks/ROADMAP.md`](tasks/ROADMAP.md) — фазы и задачи. Работа идёт строго по задачам.
14. [`open-questions.md`](open-questions.md) — вопросы к бизнесу и принятые по ним значения по умолчанию.

## Исходные материалы (не менять)

- `../ARCHITECTURE.md`, `../PROMPT_FOR_CLAUDE.md`, `../references/*` — исходное ТЗ. Эти документы детализируют его; при конфликте действуют документы из `docs/` (расхождения перечислены в ADR).
- `../mockup/crm-orders-roles.html` — эталон пользовательского сценария заказов.
