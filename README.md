# Titan Metal CRM

Flutter приложение сотрудников и администратора + Django backend. Мобильный клиент работает с API `https://api.nerj.glasscenter.kg`.

- `mobile/` — приложение Android/iOS, исходники, локальные шрифты и тесты.
- `backend/` — Django API, фоновые задачи, миграции и тесты.
- `contracts/` — OpenAPI-контракт.
- `docs/` — архитектура, решения и отчёты.
- `ops/` — эксплуатационные скрипты.
- `mockup/`, `references/` — первоначальные макеты и материалы.

Сборка и установка на iPhone: [mobile/README.md](mobile/README.md).
Backend: [backend/README.md](backend/README.md).
Обзор подготовки: [docs/IOS_HANDOFF_2026-10-05.md](docs/IOS_HANDOFF_2026-10-05.md).

В Git не включаются `.env`, ключи подписи, локальные базы, deploy-архивы, временные deliverables и UI-снимки. Для приложения сохраняется `mobile/pubspec.lock`.
