# Titan Metal private Telegram maintenance

Private-chat owner allowlist checks both Telegram sender ID and chat ID. A reset requires an expiring random confirmation button; cancel/expired/foreign/replayed callbacks cannot reset the CRM. The update offset is persisted before acting. A restart discards pending confirmations.

Commands: /start, /status, /clear, /resume, /cancel.

/clear stops web, worker and beat, dumps PostgreSQL and archives the dedicated media volume, validates both snapshots, then removes organization orders and dependents, chats/messages/attachments, incoming webhook history, realtime payloads and idempotency responses. The old integration is set inactive. Physical media is removed only after RESET_COMPLETE is produced. A restart trap brings application services back. This deployment supports exactly one organization, with an explicit guard against other tenants.

Contacts, staff, company, districts, authentication, audit records and monotonic counters remain. This does not delete messages from WhatsApp itself. /resume requires a separate confirmation after changing the connected account in Green API. Use /status to verify zero chats/orders before resuming.

Deployment: /opt/crm/telegram-control; unit: titan-telegram-control.service. Secrets are outside the repository and root-readable. Backup location: /opt/crm/backups/telegram-reset-<UTC timestamp>/database.dump and media.tar.gz. Recovery must be performed with application writers stopped.

Do not reset production as a test. Database reset tests run only against the isolated PostgreSQL test environment.

Live deployment 2026-10-04: @jannat_tehnik_bot switched from prior webhook to private polling with user authorization; owner allowlist 1076569603. Service active, ready message delivered, webhook empty. Production reset NOT performed. Tests: five bot authorization/confirmation/replay tests, four database reset and actual manage.py shell entrypoint tests passed.
