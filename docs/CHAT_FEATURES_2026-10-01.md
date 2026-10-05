# Chat upgrade — 2026-10-01

Implemented and compiled for Android:
- Search chats by name/preview and filter unread; refresh after returning from a chat.
- Conversation title, day separators, local message time, delivery status icons.
- Voice recording with cancel, 5-minute limit, retry of a failed recording, in-chat
  play/pause/seek. OGG/Opus where supported; AAC fallback converted by worker FFmpeg.
- Current GPS position with permission handling and confirmation before sending.
- Camera/gallery, files (including video), image zoom viewer and external document/video opening.
- Long-press actions: reply, copy, native forwarding, edit own text within 15 minutes,
  delete own messages for everyone within 60 hours, and delete only for the CRM user.
- Share CRM contact as a native WhatsApp contact; create native polls with 2–12 unique options.
- Preserve draft after send failure. Report failed operations; refresh every five seconds.
- Nested chat has no main bottom navigation and route animation.

Server fixes:
- Multipart idempotency hashes uploaded content without consuming the stream.
- Pending outgoing messages are claimed under a database lock; completed sends are not repeated.
- Per-message edits/deletion run outside HTTP requests and wait for provider webhook confirmation.
- Employee access uses existing Order.conversation_id (the deployed model has no reverse FK).
- Signed local-media links expire after ten minutes and recheck access; generic media serving
  cannot bypass the protected chat path. Deleted message content is removed from API responses.
- Web and worker use the same durable media volume. Deployment script backs up current sources,
  image identifiers and existing media and restores the previous services on failure.

Validation:
- 29 Django tests passed against a separate PostgreSQL container. External WhatsApp calls mocked.
- 11 Flutter tests passed, including layout, navigation, reply, alignment, draft preservation during sending,
  new incoming messages without reopening, and single-flight expired-token refresh preserving idempotency keys.
- Debug APK built and installed on emulator-5554.
- OpenAPI schema validated.
- Flutter analyzer has no errors; existing warnings/style findings remain.
- Full strict Python lint/mypy are not green: baseline errors span existing untyped services/models
  and DRF request.user typing. Diagnostics retained in deliverables/chat-ruff.txt and chat-mypy.txt.
- No model/schema change required; makemigrations --check --dry-run passes in isolated environment.

Deployment status: completed on 2026-10-02 after explicit owner approval. Backend and worker
recreated with the shared crm_chat_media volume. Backup: /opt/crm/backups/chat-20261002T063108Z,
including database-before-repair.dump and private identity-repair JSON originals.
Repaired 63 historical directions, 12 conversation titles and 12 contact names; 124 message
records updated including verified incoming peer-name metadata. A repeated dry run reports zero
changes. Working conversation API returns 22 conversations; the reported chat contains both
incoming and outgoing directions. External healthz and readyz return OK.
Documentation review also fixed GET verbs for getStateInstance/getChats and ambiguous file
upload write failures. Provider webhook flags for all implemented chat features are already yes.
Live destination approved by owner: +996990373761. Owner reauthorized WhatsApp on 2026-10-02;
getStateInstance now reports authorized. Real text, synthetic voice (AAC converted to OGG/Opus),
quoted reply, synthetic location (0,0), own contact card, native poll, forwarding, document and photo
reached read status. A disposable own test text was edited and deleted with confirmed provider webhooks.
Eight incoming messages from the approved destination were processed during verification.
Real emulator integration testing sent text via the actual application and verified it appears in the UI.
Microphone recording/playback integration remains blocked by the native permission prompt requiring user action;
do not describe the complete integration test as passing. Flutter integration runs uninstall the application
on completion; a normal debug APK was rebuilt and reinstalled afterwards.

Reliability update deployed to web, worker and beat; latest source/image rollback backup:
/opt/crm/backups/chat-reliability-20261002T072626Z. No schema changes.
- Check provider authorization before sending; display disconnected state, retain failed records and permit
  explicit retry of definitively failed own messages. Unknown outcomes cannot be blindly resent.
- Accepted API queue requests stay sending until provider confirmation; early and late receipts are reconciled.
- Persist webhook retry counts outside the failed savepoint. Recover stale pending webhook jobs every minute.
- Recovered 38 stale events (including 11 incoming messages); zero pending and zero failed at final server audit.
- Ignore old connection state events and prevent recovered history from replacing newer chat previews.
- Order history by provider time; preserve correct sender names and incoming/outgoing alignment.
- Poll foreground chat/list, show new-message navigation, preserve an in-progress draft and protect recorder transitions.
- Refresh expired sessions once for concurrent requests; keep original POST idempotency keys on replay.

Limits: this is not complete WhatsApp parity. Voice/video calls, live location tracking,
reaction sending, group administration, stories, stickers and push notifications are not
implemented. Poll creation is supported; voting happens in WhatsApp. Chat history currently
loads the latest 200 messages. Remote Green API media retention remains dependent on provider URLs.

Deployment script: ../deliverables/deploy-chat.sh. Decision: adr/0020-chat-features.md.
