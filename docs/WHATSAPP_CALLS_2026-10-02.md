# WhatsApp calls and internal message attribution — 1.0.4+6

Incoming `incomingCall` webhooks are stored as chat events (`type=call`). `offer` is ringing and does not create a missed event. `pickUp` is answered; `hungUp`/`hangUp`, `declined` and `missed` without an answered event are missed. Each provider call ID maps to one synthetic message ID. Delayed answered events upgrade the existing record; delayed hang-up events cannot downgrade it. Synthetic call events cannot be used as WhatsApp quoted replies.

Calls use existing contact/conversation access rules and realtime notifications. Employee phone masking remains applied. `call_status` is `missed` or `answered`; ordinary messages return null.

Outgoing messages show `Отправил: <sender_full_name>` inside the CRM. All existing send paths already preserve sender_user; client-visible text is unchanged. Messages sent outside the CRM do not receive an invented employee attribution.

Production deployed with database/source backup: `/opt/crm/backups/chat-incoming-calls-release-20261002T132548Z`. Green API verified authorized, incomingWebhook=yes, incomingCallWebhook=yes. Ten real previously ignored incoming call webhooks from the last day were replayed, resulting in five calls: two missed, three answered; no failed call webhooks.

Validation: 69 backend tests and 37 Flutter tests passed, including duplicate/reordered call events and internal sender labels. Signed ARM64 release and debug-signed optimized x64 emulator release built. Both running emulators updated using install -r.

Provider documentation:
- https://green-api.com/en/docs/api/receiving/notifications-format/IncomingCall/
- https://green-api.com/docs/api/recommendations/working-with-incomming-calls/

A new live call after deployment has not been initiated by the agent. Real retained webhook events were processed successfully. PortSIP remains separate and is not the source of these WhatsApp call events.

## 1.0.5+7 — call routing correction and master on order cards

Production observed incomingCall offer.from identifies the caller, whereas pickUp/hangUp.from can equal instanceData.wid (the connected account). Resolve the caller using the offer with the same instance and call ID. An own-number terminal event without an offer is retained in raw history, with no guessed chat; a later offer revisits existing terminal events. Synthetic provider message IDs remain unchanged. Regression test covers a late offer and own-number hangUp.

Moved seven wrongly routed existing calls to their callers' conversations. Verified eight actual call records against offers. The empty mistaken own-number conversation (32) is archived, has zero messages and zero unread count. Deployment backup: /opt/crm/backups/chat-call-routing-release-20261002T133528Z.

Order cards display engineering icon plus Мастер: <assignee.full_name>, using the existing single employee assignment. Flutter card test passed. Conversation tests: 37 passed; affected Flutter suite: 12 passed, followed by four completion/card tests after adding the card test.
