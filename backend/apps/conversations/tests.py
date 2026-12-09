from datetime import timedelta
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import Mock, patch

from django.core import signing
from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase, override_settings
from django.utils import timezone

from apps.accounts.models import Organization, User
from apps.core.errors import Conflict, Forbidden, ValidationFailed
from apps.core.idempotency import _hash
from apps.whatsapp.handlers import _message_mutation
from apps.whatsapp.models import WhatsAppInstance
from apps.whatsapp.tasks import _prepare_send, message_action_task

from .models import Conversation, Message
from .selectors import conversation_list, messages_for
from .serializers import ConversationSerializer, MessageSerializer
from .services import (
    archive_conversation,
    chat_media_path,
    mark_read,
    request_message_action,
    send_structured,
    send_text,
)


class ChatFeaturesTests(TestCase):
    def test_fresh_incoming_chat_moves_to_top_ahead_of_empty_chat(self):
        from datetime import UTC, datetime

        from apps.whatsapp.handlers import _incoming_message
        from .selectors import conversation_list

        active = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="996700000021@c.us",
            last_message_at=datetime.fromtimestamp(200, UTC),
        )
        empty = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="996700000022@c.us",
        )

        def receive(chat_id, timestamp):
            _incoming_message(self.instance, {
                "typeWebhook": "incomingMessageReceived",
                "idMessage": f"message-{timestamp}",
                "timestamp": timestamp,
                "senderData": {"chatId": chat_id},
                "messageData": {"typeMessage": "textMessage", "textMessageData": {
                    "textMessage": f"Message {timestamp}",
                }},
            })

        self.assertEqual(conversation_list(self.actor).first().pk, active.pk)
        receive(empty.wa_chat_id, 300)
        self.assertEqual(conversation_list(self.actor).first().pk, empty.pk)
        receive(active.wa_chat_id, 100)
        self.assertEqual(conversation_list(self.actor).first().pk, empty.pk)

    def test_message_history_paginates_equal_timestamps_without_gaps(self):
        from django.utils import timezone
        from rest_framework.test import APIClient

        stamp = timezone.now()
        Message.objects.filter(pk=self.msg.pk).update(provider_timestamp=stamp)
        older = Message.objects.bulk_create([
            Message(
                organization=self.org,
                conversation=self.conv,
                provider_timestamp=stamp,
                direction=Message.IN,
                text=str(i),
            )
            for i in range(204)
        ])
        hidden = older[-2]
        Message.objects.filter(pk=hidden.pk).update(payload={"hidden_user_ids": [self.actor.id]})
        client = APIClient()
        client.force_authenticate(self.actor)
        url = f"/api/v1/conversations/{self.conv.id}/messages"
        page = client.get(url, secure=True).json()
        self.assertEqual(len(page["results"]), 200)
        self.assertEqual(page["results"][0]["id"], older[-1].pk)
        next_page = client.get(url, {"before_id": page["next_before_id"]}, secure=True).json()
        self.assertIsNone(next_page["next_before_id"])
        combined = [row["id"] for row in page["results"] + next_page["results"]]
        self.assertEqual(
            combined,
            sorted({self.msg.pk, *(row.pk for row in older)} - {hidden.pk}, reverse=True),
        )

    def test_latest_location_reads_full_history_and_skips_deleted_or_hidden(self):
        from .selectors import latest_location

        location = Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="in",
            type="location",
            text="",
            status="received",
            provider_timestamp=timezone.now() - timedelta(days=1),
            payload={"latitude": 0, "longitude": 0},
        )
        Message.objects.bulk_create(
            [
                Message(
                    organization=self.org,
                    conversation=self.conv,
                    direction="in",
                    type="text",
                    text="Later",
                    status="received",
                )
                for _ in range(205)
            ]
        )
        self.assertEqual(latest_location(self.actor, self.conv.id).id, location.id)
        newer = Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="in",
            type="location",
            text="",
            status="received",
            payload={"locationMessageData": {"latitude": 40.5, "longitude": 72.8}},
        )
        self.assertEqual(latest_location(self.actor, self.conv.id).id, newer.id)
        newer.payload["hidden_user_ids"] = [self.actor.id]
        newer.save()
        self.assertEqual(latest_location(self.actor, self.conv.id).id, location.id)
        location.deleted_at = timezone.now()
        location.save()
        self.assertIsNone(latest_location(self.actor, self.conv.id))

    def test_latest_location_does_not_expose_other_organization_chat(self):
        from .selectors import latest_location
        from apps.core.errors import NotFound

        other_org = Organization.objects.create(name="Other", slug="other")
        employee = User.objects.create(
            organization=other_org, phone="+996700000088", role="employee"
        )
        with self.assertRaises(NotFound):
            latest_location(employee, self.conv.id)

    def test_latest_location_ignores_newer_operator_location(self):
        from .selectors import latest_location

        incoming = Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="in",
            type="location",
            text="",
            status="received",
            payload={"latitude": 40.5, "longitude": 72.8},
        )
        Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="out",
            type="location",
            text="",
            status="sent",
            payload={"latitude": 0, "longitude": 0},
        )
        self.assertEqual(latest_location(self.actor, self.conv.id).id, incoming.id)

    def test_old_state_webhook_cannot_disconnect_reauthorized_account(self):
        from apps.whatsapp.handlers import _state_instance_changed

        self.instance.state = "authorized"
        self.instance.state_checked_at = timezone.now()
        self.instance.save()
        _state_instance_changed(
            self.instance, {"timestamp": 1790812800, "stateInstance": "notAuthorized"}
        )
        self.instance.refresh_from_db()
        self.assertEqual(self.instance.state, "authorized")

    @patch("apps.whatsapp.tasks.process_inbound_webhook.delay")
    def test_recovery_enqueues_only_stale_pending_events(self, enqueue):
        from apps.whatsapp.models import InboundWebhook
        from apps.whatsapp.tasks import recover_inbound

        event = InboundWebhook.objects.create(
            instance=self.instance,
            type_webhook="incomingMessageReceived",
            dedupe_key="lost-task",
            payload={},
        )
        recover_inbound()
        enqueue.assert_not_called()
        InboundWebhook.objects.filter(pk=event.id).update(
            received_at=timezone.now() - timedelta(minutes=2)
        )
        recover_inbound()
        enqueue.assert_called_once_with(event.id)

    def test_recovered_old_message_does_not_replace_newer_chat_preview(self):
        from apps.whatsapp.handlers import _incoming_message

        self.conv.last_message_at = timezone.now()
        self.conv.last_message_preview = "Latest"
        self.conv.is_archived = True
        self.conv.save()
        _incoming_message(
            self.instance,
            {
                "typeWebhook": "incomingMessageReceived",
                "idMessage": "old-in",
                "timestamp": 1790812800,
                "senderData": {"chatId": self.conv.wa_chat_id},
                "messageData": {
                    "typeMessage": "textMessage",
                    "textMessageData": {"textMessage": "Old"},
                },
            },
        )
        self.conv.refresh_from_db()
        self.assertFalse(self.conv.is_archived)
        self.assertEqual(self.conv.last_message_preview, "Latest")
        self.assertEqual(
            messages_for(self.actor, self.conv.id).last().provider_message_id, "old-in"
        )

    def test_archive_hides_chat_without_deleting_history(self):
        from rest_framework.test import APIClient

        message_count = self.conv.messages.count()
        client = APIClient()
        client.force_authenticate(self.actor)

        response = client.delete(f"/api/v1/conversations/{self.conv.id}", secure=True)

        self.assertEqual(response.status_code, 204)
        self.conv.refresh_from_db()
        self.assertTrue(self.conv.is_archived)
        self.assertEqual(self.conv.messages.count(), message_count)
        self.assertFalse(conversation_list(self.actor).filter(pk=self.conv.id).exists())

    def test_only_admin_can_archive_chat(self):
        employee = User.objects.create(
            organization=self.org,
            phone="+996700000099",
            role="employee",
        )

        with self.assertRaises(Forbidden):
            archive_conversation(actor=employee, conversation_id=self.conv.id)

    @patch("apps.whatsapp.tasks.send_message_task.delay")
    def test_manual_retry_enqueues_once_and_preserves_message(self, enqueue):
        self.msg.status = "failed"
        self.msg.payload = {"send_error": "not_authorized"}
        self.msg.save()
        with self.captureOnCommitCallbacks(execute=True):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="retry",
            )
        enqueue.assert_called_once_with(self.msg.id)
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "pending")
        self.assertIsNone(self.msg.provider_message_id)
        self.assertNotIn("send_error", self.msg.payload)
        with self.assertRaises(Conflict):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="retry",
            )

    def test_unknown_outcome_cannot_be_retried(self):
        self.msg.status = "unknown"
        self.msg.save()
        with self.assertRaises(Conflict):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="retry",
            )

    @patch("apps.whatsapp.tasks._connection_state", return_value="notAuthorized")
    def test_disconnected_account_does_not_enqueue_provider_send(self, state):
        from apps.whatsapp.tasks import _ready_to_send

        client = Mock()
        self.assertFalse(_ready_to_send(Mock(), self.msg, client))
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "failed")
        self.assertEqual(self.msg.payload["send_error"], "not_authorized")
        client.send_message.assert_not_called()

    def test_exhausted_send_retries_finish_as_failed(self):
        from apps.whatsapp.client import GreenApiError
        from apps.whatsapp.tasks import _handle_error

        task = Mock(max_retries=3)
        task.request.retries = 3
        _handle_error(task, self.msg, GreenApiError("busy", retryable=True))
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "failed")
        task.retry.assert_not_called()

    def test_wazzup_bad_contact_is_exposed_as_recipient_not_registered(self):
        from apps.whatsapp.tasks import _handle_error
        from apps.whatsapp.wazzup import WazzupError

        task = Mock(max_retries=3)
        task.request.retries = 0
        _handle_error(
            task,
            self.msg,
            WazzupError(
                "rejected", status_code=400, body={"error": {"code": "BAD_CONTACT"}}
            ),
        )
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "failed")
        self.assertEqual(self.msg.payload["send_error_code"], "recipient_not_registered")
        self.assertEqual(
            MessageSerializer(self.msg).data["send_error_code"],
            "recipient_not_registered",
        )

    def test_early_receipt_is_replayed_after_send_response(self):
        from apps.whatsapp.models import InboundWebhook
        from apps.whatsapp.tasks import _finalize

        self.msg.provider_message_id = None
        self.msg.status = "sending"
        self.msg.save()
        InboundWebhook.objects.create(
            instance=self.instance,
            type_webhook="outgoingMessageStatus",
            dedupe_key="early-receipt",
            status="processed",
            payload={"idMessage": "early", "status": "read"},
        )
        _finalize(self.msg, "early")
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "read")

    def test_late_delivery_resolves_unknown_outcome(self):
        from apps.whatsapp.handlers import _status

        self.msg.status = "unknown"
        self.msg.save()
        _status(self.instance, {"idMessage": "original", "status": "read"})
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "read")

    def test_webhook_failure_commits_attempt_before_retry(self):
        from apps.whatsapp.models import InboundWebhook
        from apps.whatsapp.tasks import process_inbound_webhook

        event = InboundWebhook.objects.create(
            instance=self.instance,
            type_webhook="incomingMessageReceived",
            dedupe_key="retry-test",
            payload={},
        )
        with (
            patch("apps.whatsapp.tasks.dispatch", side_effect=ValueError("bad payload")),
            patch.object(process_inbound_webhook, "retry", side_effect=RuntimeError("retry")),
        ):
            with self.assertRaises(RuntimeError):
                process_inbound_webhook(event.id)
        event.refresh_from_db()
        self.assertEqual(event.attempts, 1)
        self.assertEqual(event.status, "pending")

    def test_finalizing_does_not_claim_delivery_or_downgrade_read(self):
        from apps.whatsapp.tasks import _finalize

        self.msg.provider_message_id = None
        self.msg.status = "sending"
        self.msg.save(update_fields=["provider_message_id", "status"])
        _finalize(self.msg, "accepted")
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "sending")
        Message.objects.filter(pk=self.msg.id).update(status="read")
        _finalize(self.msg, "accepted")
        self.msg.refresh_from_db()
        self.assertEqual(self.msg.status, "read")

    @patch("apps.whatsapp.tasks.get_credentials", return_value=Mock())
    @patch("apps.whatsapp.tasks.GreenApiClient")
    def test_action_preserves_webhook_confirmation_received_during_request(self, client, creds):
        msg = request_message_action(
            actor=self.actor,
            conversation_id=self.conv.id,
            message_id=self.msg.id,
            action="edit",
            text="Confirmed",
        )
        client.return_value.edit_message.side_effect = lambda **kwargs: self._webhook(
            "editedMessage", {"stanzaId": "original", "textMessage": "Confirmed"}
        )
        message_action_task(msg.id, msg.payload["message_action"]["id"])
        msg.refresh_from_db()
        self.assertEqual(msg.payload["message_action"]["state"], "confirmed")

    def test_green_read_methods_use_get_and_delete_accepts_empty_response(self):
        import httpx
        from apps.whatsapp.client import GreenApiClient
        from apps.whatsapp.config import InstanceCredentials

        client = GreenApiClient(
            creds=InstanceCredentials(
                id_instance="test",
                api_url="https://example.invalid",
                token="dummy",
                media_url="",
                webhook_token="",
                webhook_slug="",
            )
        )
        with patch("apps.whatsapp.client.httpx.Client") as factory:
            request = factory.return_value.__enter__.return_value.request
            request.return_value = httpx.Response(200, json={"stateInstance": "authorized"})
            self.assertEqual(client.get_state_instance()["stateInstance"], "authorized")
            self.assertEqual(request.call_args.args[0], "GET")
            self.assertNotIn("json", request.call_args.kwargs)
            request.return_value = httpx.Response(200, json=[{"id": "test@c.us"}])
            self.assertEqual(len(client.get_chats()), 1)
            self.assertEqual(request.call_args.args[0], "GET")
            request.return_value = httpx.Response(200, content=b"")
            self.assertEqual(client.delete_message(chat_id="test@c.us", message_id="test"), {})
            self.assertEqual(request.call_args.args[0], "POST")

    def test_phone_outgoing_does_not_name_peer_or_increment_unread(self):
        from apps.whatsapp.handlers import _incoming_message

        body = {
            "typeWebhook": "outgoingMessageReceived",
            "idMessage": "phone-out",
            "timestamp": 1790812800,
            "senderData": {"chatId": "996700000099@c.us", "senderName": "Our operator"},
            "messageData": {
                "typeMessage": "textMessage",
                "textMessageData": {"textMessage": "Hello"},
            },
        }
        _incoming_message(self.instance, body)
        conv = Conversation.objects.get(wa_chat_id="996700000099@c.us")
        self.assertEqual(ConversationSerializer(conv).data["title"], "+996700000099")
        self.assertEqual(conv.unread_count, 0)
        self.assertEqual(conv.messages.get().direction, "out")
        body.update(typeWebhook="incomingMessageReceived", idMessage="peer-in")
        body["senderData"].update(sender="996700000099@c.us", senderName="Peer")
        _incoming_message(self.instance, body)
        conv.refresh_from_db()
        self.assertEqual(ConversationSerializer(conv).data["title"], "Peer")
        self.assertEqual(conv.unread_count, 1)

    def test_poll_options_must_be_distinct(self):
        with self.assertRaises(ValidationFailed):
            send_structured(
                actor=self.actor,
                conversation_id=self.conv.id,
                data={"poll_question": "Question", "poll_options": ["Same", "Same"]},
            )
        msg = send_structured(
            actor=self.actor,
            conversation_id=self.conv.id,
            data={"poll_question": "Question", "poll_options": ["Yes", "No"]},
        )
        self.assertEqual(msg.type, "poll")
        self.assertEqual(msg.payload["poll_options"], ["Yes", "No"])

    def test_forward_uses_native_provider_id(self):
        msg = send_structured(
            actor=self.actor, conversation_id=self.conv.id, data={"forward_message_id": self.msg.id}
        )
        self.assertEqual(msg.payload["forward_provider_id"], "original")
        self.assertEqual(msg.text, "Hello")

    def test_contact_must_belong_to_organization(self):
        from apps.contacts.models import Contact, ContactPhone

        contact = Contact.objects.create(organization=self.org, display_name="Test contact")
        ContactPhone.objects.create(
            organization=self.org, contact=contact, e164="+996700000005", is_primary=True
        )
        msg = send_structured(
            actor=self.actor, conversation_id=self.conv.id, data={"contact_id": contact.id}
        )
        self.assertEqual(msg.payload["contact"]["phoneContact"], 996700000005)
        other_org = Organization.objects.create(name="Other", slug="other")
        contact.organization = other_org
        contact.save(update_fields=["organization"])
        with self.assertRaises(ValidationFailed):
            send_structured(
                actor=self.actor, conversation_id=self.conv.id, data={"contact_id": contact.id}
            )

    def test_signed_media_requires_valid_access_and_filename(self):
        with TemporaryDirectory() as directory, override_settings(MEDIA_ROOT=Path(directory)):
            path = Path(directory) / "chats" / str(self.conv.id) / "voice.ogg"
            path.parent.mkdir(parents=True)
            path.write_bytes(b"test audio")
            self.msg.payload = {"local_media_url": f"/media/chats/{self.conv.id}/voice.ogg"}
            self.msg.save(update_fields=["payload"])
            token = signing.dumps(
                {
                    "conversation_id": self.conv.id,
                    "filename": "voice.ogg",
                    "user_id": self.actor.id,
                },
                salt="chat-media",
            )
            self.assertEqual(
                chat_media_path(conversation_id=self.conv.id, filename="voice.ogg", token=token),
                path,
            )
            with self.assertRaises(Forbidden):
                chat_media_path(conversation_id=self.conv.id, filename="other.ogg", token=token)
            with self.assertRaises(Forbidden):
                chat_media_path(conversation_id=self.conv.id, filename="voice.ogg", token="invalid")

    def setUp(self):
        self.org = Organization.objects.create(name="Test", slug="chat-test")
        self.actor = User.objects.create(organization=self.org, phone="+996700000001", role="admin")
        self.other = User.objects.create(organization=self.org, phone="+996700000002", role="admin")
        self.instance = WhatsAppInstance.objects.create(
            organization=self.org, id_instance="test-instance", api_url="https://example.invalid"
        )
        self.conv = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="test@c.us"
        )
        self.msg = Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="out",
            sender_user=self.actor,
            provider_message_id="original",
            text="Hello",
            status="sent",
        )

    def test_multipart_hash_preserves_file_and_detects_changed_content(self):
        file = SimpleUploadedFile("voice.ogg", b"first", content_type="audio/ogg")
        file.seek(2)
        original = _hash({"file": file}, "POST", "/messages")
        self.assertEqual(file.tell(), 2)
        self.assertEqual(original, _hash({"file": file}, "POST", "/messages"))
        changed = SimpleUploadedFile("voice.ogg", b"other", content_type="audio/ogg")
        self.assertNotEqual(original, _hash({"file": changed}, "POST", "/messages"))

    @patch("apps.whatsapp.tasks.send_message_task.delay", side_effect=ConnectionError("down"))
    def test_broker_failure_keeps_message_pending_without_failing_request(self, enqueue):
        with self.assertLogs("apps.conversations.services", level="ERROR"):
            with self.captureOnCommitCallbacks(execute=True):
                msg = send_text(
                    actor=self.actor,
                    conversation_id=self.conv.id,
                    text="Stored while broker is down",
                )
        enqueue.assert_called_once_with(msg.id)
        msg.refresh_from_db()
        self.assertEqual(msg.status, "pending")

    @patch("apps.whatsapp.tasks.send_message_task.delay")
    def test_outbound_recovery_enqueues_stale_pending_message(self, enqueue):
        from apps.whatsapp.tasks import recover_outbound

        msg = Message.objects.create(
            organization=self.org,
            conversation=self.conv,
            direction="out",
            sender_user=self.actor,
            type="text",
            text="Recover me",
            status="pending",
        )
        recover_outbound()
        enqueue.assert_not_called()
        Message.objects.filter(pk=msg.id).update(
            updated_at=timezone.now() - timedelta(minutes=2)
        )
        recover_outbound()
        enqueue.assert_called_once_with(msg.id)

    def test_quote_is_bound_to_same_conversation(self):
        msg = send_text(
            actor=self.actor,
            conversation_id=self.conv.id,
            text="Reply",
            quoted_message_id=self.msg.id,
        )
        self.assertEqual(msg.quoted_id, self.msg.id)
        another = Conversation.objects.create(
            organization=self.org, instance=self.instance, wa_chat_id="other@c.us"
        )
        with self.assertRaises(ValidationFailed):
            send_text(
                actor=self.actor,
                conversation_id=another.id,
                text="Reply",
                quoted_message_id=self.msg.id,
            )

    def test_edit_only_own_messages(self):
        with self.assertRaises(Forbidden):
            request_message_action(
                actor=self.other,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="edit",
                text="New",
            )

    def test_time_windows(self):
        Message.objects.filter(pk=self.msg.id).update(
            provider_timestamp=timezone.now() - timedelta(minutes=16)
        )
        with self.assertRaises(ValidationFailed):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="edit",
                text="New",
            )
        Message.objects.filter(pk=self.msg.id).update(
            provider_timestamp=timezone.now() - timedelta(hours=61)
        )
        with self.assertRaises(Conflict):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="delete",
            )

    def test_duplicate_action_does_not_enqueue_twice(self):
        request_message_action(
            actor=self.actor, conversation_id=self.conv.id, message_id=self.msg.id, action="delete"
        )
        with self.assertRaises(Conflict):
            request_message_action(
                actor=self.actor,
                conversation_id=self.conv.id,
                message_id=self.msg.id,
                action="delete",
            )

    def test_read_checks_access(self):
        employee = User.objects.create(
            organization=self.org, phone="+996700000003", role="employee"
        )
        with self.assertRaises(Forbidden):
            mark_read(actor=employee, conversation_id=self.conv.id)

    def test_zero_coordinates_are_preserved(self):
        self.msg.payload = {"latitude": 0, "longitude": 0}
        data = MessageSerializer(self.msg).data
        self.assertEqual(data["latitude"], 0)
        self.assertEqual(data["longitude"], 0)

    def test_hide_is_per_user_and_keeps_messages_without_hidden_list(self):
        self.assertEqual(messages_for(self.actor, self.conv.id).count(), 1)
        request_message_action(
            actor=self.actor, conversation_id=self.conv.id, message_id=self.msg.id, action="hide"
        )
        self.assertEqual(messages_for(self.actor, self.conv.id).count(), 0)
        self.assertEqual(messages_for(self.other, self.conv.id).count(), 1)

    def test_deleted_message_does_not_expose_content(self):
        self.msg.deleted_at = timezone.now()
        self.msg.payload = {"download_url": "https://example.invalid/private"}
        data = MessageSerializer(self.msg).data
        self.assertEqual(data["text"], "")
        self.assertIsNone(data["media_url"])

    @patch("apps.whatsapp.tasks.get_credentials", return_value=Mock())
    @patch("apps.whatsapp.tasks.GreenApiClient")
    def test_action_waits_for_webhook_and_worker_is_idempotent(self, client, creds):
        msg = request_message_action(
            actor=self.actor,
            conversation_id=self.conv.id,
            message_id=self.msg.id,
            action="edit",
            text="New",
        )
        operation = msg.payload["message_action"]["id"]
        message_action_task(msg.id, operation)
        message_action_task(msg.id, operation)
        client.return_value.edit_message.assert_called_once()
        msg.refresh_from_db()
        self.assertEqual(msg.text, "Hello")
        self.assertEqual(msg.payload["message_action"]["state"], "accepted")
        self._webhook("editedMessage", {"stanzaId": "original", "textMessage": "New"})
        msg.refresh_from_db()
        self.assertEqual(msg.text, "New")
        self.assertIsNotNone(msg.edited_at)
        self._webhook("deletedMessage", {"stanzaId": "original"})
        msg.refresh_from_db()
        self.assertIsNotNone(msg.deleted_at)

    def _webhook(self, kind, data):
        _message_mutation(
            self.instance,
            {
                "messageData": {"typeMessage": kind, f"{kind}Data": data},
                "senderData": {"chatId": self.conv.wa_chat_id},
                "timestamp": int(timezone.now().timestamp()),
            },
        )

    @patch("apps.whatsapp.tasks.get_credentials", return_value=Mock())
    def test_sent_message_cannot_be_sent_again(self, creds):
        msg, client = _prepare_send(self.msg.id)
        self.assertIsNone(msg)
        self.assertIsNone(client)


class IncomingCallTests(TestCase):
    def setUp(self):
        from apps.whatsapp.models import WhatsAppInstance
        self.org = Organization.objects.create(name="Calls", slug="calls")
        self.instance = WhatsAppInstance.objects.create(organization=self.org, id_instance="calls", api_url="https://example.invalid")

    def deliver(self, status, call_id="call-one"):
        from apps.whatsapp.handlers import dispatch
        from apps.whatsapp.models import InboundWebhook
        event = InboundWebhook(instance=self.instance, payload={"typeWebhook":"incomingCall", "status":status, "from":"996990373761@c.us", "idMessage":call_id, "timestamp":1790940000})
        dispatch(event)

    def test_offer_not_missed_and_terminal_retry_creates_one_record(self):
        self.deliver("offer")
        self.assertEqual(Message.objects.count(), 0)
        self.deliver("declined")
        self.deliver("declined")
        self.deliver("missed")
        msg = Message.objects.get()
        self.assertEqual(msg.type, "call")
        self.assertEqual(msg.text, "Пропущенный звонок")
        self.assertEqual(MessageSerializer(msg).data["call_status"], "missed")
        self.assertEqual(msg.conversation.unread_count, 1)
        self.assertEqual(msg.conversation.last_message_preview, "Пропущенный звонок")

    def test_answered_call_never_downgraded_by_delayed_missed_event(self):
        self.deliver("declined")
        self.deliver("pickUp")
        self.deliver("hungUp")
        msg = Message.objects.get()
        self.assertEqual(msg.payload["call_status"], "answered")
        self.assertEqual(msg.text, "Входящий звонок принят")
        self.assertEqual(msg.conversation.last_message_preview, msg.text)

    def test_different_calls_remain_separate_and_invalid_status_ignored(self):
        self.deliver("hungUp", "first")
        self.deliver("declined", "second")
        self.deliver("unknown", "third")
        self.assertEqual(Message.objects.count(), 2)

    def test_sender_name_is_internal_metadata_without_changing_text(self):
        user=User.objects.create(organization=self.org, phone="+996700000002", role="employee", full_name="Мирлан")
        conversation=Conversation.objects.create(organization=self.org, instance=self.instance, wa_chat_id="996990373761@c.us")
        msg=Message.objects.create(organization=self.org, conversation=conversation, direction="out", sender_user=user, type="text", text="Будем через час")
        data=MessageSerializer(msg).data
        self.assertEqual(data["sender_full_name"], "Мирлан")
        self.assertEqual(data["text"], "Будем через час")

    def test_terminal_from_own_number_routes_to_offer_peer_even_when_offer_is_late(self):
        from apps.whatsapp.models import InboundWebhook
        from apps.whatsapp.handlers import dispatch
        own = "996550998609@c.us"
        peer = "996990373761@c.us"
        terminal = InboundWebhook.objects.create(instance=self.instance, type_webhook="incomingCall", dedupe_key="terminal", payload={"typeWebhook":"incomingCall", "status":"hangUp", "from":own, "instanceData":{"wid":own}, "idMessage":"late", "timestamp":1790940000})
        dispatch(terminal)
        self.assertFalse(Message.objects.exists())
        offer = InboundWebhook.objects.create(instance=self.instance, type_webhook="incomingCall", dedupe_key="offer", payload={"typeWebhook":"incomingCall", "status":"offer", "from":peer, "instanceData":{"wid":own}, "idMessage":"late", "timestamp":1790939990})
        dispatch(offer)
        dispatch(terminal)
        msg=Message.objects.get()
        self.assertEqual(msg.conversation.wa_chat_id, peer)
        self.assertEqual(msg.payload["call_status"], "missed")
        self.assertFalse(Conversation.objects.filter(wa_chat_id=own).exists())
