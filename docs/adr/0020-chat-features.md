# ADR-0020 — Chat functionality (2026-10-01)

Requested by project owner: professional chat with WhatsApp messaging features,
including voice, location and deletion. Scope authorizes mobile, API and dependency
changes. No schema change is needed: quoted, payload, edited_at and deleted_at exist.

Decisions:
- Record OGG/Opus on Android; playback inside the chat. Add record 5.2.1,
  audioplayers 6.x, geolocator 13.0.2, geolocator_android 4.6.1 for Flutter 3.24
  compatibility, and mime for upload content types. Android compileSdk 35.
- Keep current 15 MiB upload limit. Multipart idempotency hashes content while
  preserving stream position. Web and worker must share durable media storage.
- Replies must reference a sent, accessible message in the same conversation.
- Edit/delete are asynchronous Celery operations; API acceptance is not confirmation.
  Webhook updates the original message. Edit only own outgoing text within 15 minutes;
  delete for everyone only own outgoing messages within 60 hours. Green API docs:
  https://green-api.com/en/docs/api/service/EditMessage/
  https://green-api.com/en/docs/api/service/DeleteMessage/
- Delete for me hides the message only for the authenticated CRM account using
  payload.hidden_user_ids. Original data remains for audit and other employees.
- Until websocket broadcasting is implemented, refresh open chats every five seconds.
  No decorative route animations; nested chat hides main navigation.
- Test external calls with mocks against isolated PostgreSQL. Live test destination
  authorized by owner: +996990373761. Never send to other customer conversations.

Deployment: source, worker and media volume change together. Copy existing media before
recreating the web container. Enable editedMessageWebhook/deletedMessageWebhook only
for the CRM instance after approval; preserve all other Green API settings.

Remaining parity areas must be tracked explicitly: voice/video calls, live location,
polls, reactions, groups, stickers, status stories and push notifications. Do not expose
nonfunctional buttons or claim complete WhatsApp parity.
