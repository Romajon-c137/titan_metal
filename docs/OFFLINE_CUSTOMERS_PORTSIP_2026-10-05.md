# Titan Metal 1.0.8+10 — offline clients and PortSIP handoff

Order creation/editing now provides Новый клиент directly in the client section, plus Добавить нового клиента in the contact search sheet. Name or phone typed into the search is prefilled in the contact form. Successful creation returns the actual Contact and selects it without losing order fields or photos. Cancelling preserves the draft. Existing contact-management navigation still receives the original boolean success result.

Manual contacts no longer claim a WhatsApp chat exists solely because their phone can be formatted into a chat ID. create_contact populates wa_chat_id only if an actual private conversation exists for that organization. Later incoming WhatsApp messages link the saved contact through existing phone lookup. Offline orders use conversation_id=null and do not require any WhatsApp instance.

PortSIP Softphone: inspected the Google Play-stamped 13.2.9 split APK. Signing certificate SHA256 d6ea1fe04093a3e850b9486e5a109cc0135cce408094dc40258774fe82466dc9 verified. Manifest registers ACTION_DIAL tel to PortIncallActivity and ACTION_CALL tel/sip to PortActivityLogin. PortActivityLogin forwards only ACTION_CALL data to PortActivityMain as com.portgo.action.CALL; Main forwards the URI to its numbers tab. Native integration now uses ACTION_CALL tel first, then sip, always scoped to com.portgo. No SIM fallback and no speculative extra names.

Actual app binary was downloaded only for inspection and remains outside the project in Codex cache. It is not bundled in Titan Metal. Installation on the existing x64 emulators failed with INSTALL_FAILED_NO_MATCHING_ABIS because this release ships ARM64 native libraries. A registered physical Android phone is required to verify the actual outgoing SIP call; this has not yet been performed.

Validation: all 39 Flutter tests passed before adding the direct client button; affected eight workflow tests passed afterward. Backend contacts/orders/conversations suite: 59 passed, including creation of a contact and order with no WhatsApp instance or conversation.
