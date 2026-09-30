# Фаза 4 — Сервер

Читать: 08-infrastructure целиком. Можно начинать после T-2.13, параллельно с фазой 3.

**Распределение ролей:** исполнитель готовит файлы в репозитории. Команды на сервере запускает человек или архитектор по SSH. Секреты в `.env` на сервере заполняет **владелец**, исполнитель их не видит.

---

## T-4.1 Prod-образ и compose
**Сделать:** стейджи `prod` и `worker` в `backend/Dockerfile` (без dev-зависимостей, `collectstatic`, `whitenoise`); `deploy/compose.prod.yaml` по §8.4 (restart `unless-stopped`, лимиты памяти, логи `json-file` с ротацией `max-size: 10m, max-file: 5`, БД и Redis без публикации портов).
**Критерии:** `docker compose -f deploy/compose.prod.yaml config` валиден; образ < 400 МБ (worker с ffmpeg < 600 МБ); контейнер работает не от root.

## T-4.2 Caddy и HTTPS
**Сделать:** `deploy/Caddyfile`: домен из env `{$DOMAIN}`, проксирование `/api/*`, `/ws/*`, `/{$DJANGO_ADMIN_PATH}*`, `/static/*`, `/healthz`, `/readyz` на `web:8000`; заголовки безопасности; лимит тела 30 МБ (под медиа); остальные пути → 404.
**Критерии:** WebSocket проходит через Caddy (проверка `websocat wss://...` на staging).

## T-4.3 deploy.sh и подготовка сервера
**Сделать:**
1. `deploy/scripts/deploy.sh` по §8.4 с `set -euo pipefail` и остановкой при провале `readyz`.
2. `deploy/README.md`: подготовка чистого Ubuntu LTS (пользователь `deploy`, SSH только по ключу, `ufw`, Docker, `unattended-upgrades`), первый запуск, создание суперпользователя, обновление, откат (`git checkout <prev-tag>` + deploy; миграции назад не откатываются, см. правила миграций).
**Критерии:** по README человек без контекста поднимает сервер с нуля.

## T-4.4 Бэкапы
**Сделать:** `backup.sh` / `restore.sh` по §8.5, cron-пример, инструкция проверки восстановления.
**Критерии:** восстановление дампа на локальный compose проходит, `/readyz` зелёный, заказы на месте.

## T-4.5 Наблюдаемость и smoke-тест
**Сделать:** подключение Sentry по `SENTRY_DSN`; `deploy/scripts/smoke.sh` (healthz, readyz, login тестовым пользователем из env, `GET /orders`, получение WS-тикета).
**Критерии:** smoke зелёный на staging.
