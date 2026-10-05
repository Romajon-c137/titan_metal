# Green API integration review — 2026-10-02

Reviewed the official WhatsApp API documentation, rather than Telegram, MAX or WABA variants.

## Identity and direction

An outgoing event identifies the connected account in senderData.sender/senderName. The peer
is identified by senderData.chatId, and chatName describes the conversation. An incoming
senderName is accepted as the private peer's name only when sender equals chatId. Groups use
their conversation title, never the last participant's name. A phone fallback remains valid
when no verified name is available.

Sources: [outgoing events](https://green-api.com/docs/api/receiving/notifications-format/outgoing-message/Webhook-OutgoingMessageReceived/),
[name recommendations](https://green-api.com/en/docs/api/recommendations/how-to-get-contact-name/).

Historical correction matched saved webhook instance + chatId + idMessage, preserved message
content and originals in a private backup, corrected outgoing statuses previously stored as
received, and stored verified peer metadata. Unread counters were not guessed from old events:
their historical read boundary is unknown. New phone sends do not increment unread counts.

## Methods and confirmations

| Operation | Confirmed contract |
| --- | --- |
| getStateInstance / getChats / getSettings | GET, no JSON request body |
| sendMessage | POST; quotedMessageId belongs to the target chat |
| sendFileByUpload | multipart POST to configured media host; extension determines presentation |
| sendLocation | POST with chatId, latitude, longitude, optional nameLocation |
| sendContact | POST with chatId and contact object |
| sendPoll | POST with message, options containing optionName, multipleAnswers |
| forwardMessages | POST with chatId, chatIdFrom and messages IDs |
| editMessage | POST using original idMessage; text only, 15 minute window |
| deleteMessage | POST using original idMessage; success may have an empty body; everyone window 60 hours |

Editing/deletion HTTP acceptance is not treated as confirmed message mutation: the matching
provider event is required. A file-upload write error has an ambiguous outcome and is not
automatically retried. Incoming audio uses fileMessageData; duration is not guaranteed in the
documented webhook, so the player obtains it from the media.

Sources: [state](https://green-api.com/en/docs/api/account/GetStateInstance/),
[chats](https://green-api.com/en/docs/api/service/GetChats/),
[file upload](https://green-api.com/en/docs/api/sending/SendFileByUpload/),
[incoming media](https://green-api.com/en/docs/api/receiving/notifications-format/incoming-message/ImageMessage/),
[location](https://green-api.com/en/docs/api/sending/SendLocation/),
[contacts](https://green-api.com/en/docs/api/sending/SendContact/),
[polls](https://green-api.com/en/docs/api/sending/SendPoll/),
[forward](https://green-api.com/en/docs/api/sending/ForwardMessages/),
[edit](https://green-api.com/en/docs/api/service/EditMessage/),
[delete](https://green-api.com/en/docs/api/service/DeleteMessage/).

## Working instance

Read-only getSettings confirms incomingWebhook, outgoingMessageWebhook,
outgoingAPIMessageWebhook, outgoingWebhook, editedMessageWebhook, deletedMessageWebhook and
pollMessageWebhook are already enabled. No provider settings were changed. See
[GetSettings](https://green-api.com/en/docs/api/account/GetSettings/) and
[edit/delete recommendations](https://green-api.com/en/docs/api/recommendations/working-with-method-edit-delete-message/).

Deployment health checks pass; 17 Django and 7 Flutter tests pass. The live instance currently
reports notAuthorized. Reconnection by the owner is required before end-to-end live messaging.
