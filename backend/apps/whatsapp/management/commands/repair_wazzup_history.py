from django.core.management.base import BaseCommand
from django.db import transaction

from apps.conversations.models import Conversation, Message
from apps.whatsapp.handlers import wazzup_coordinates
from apps.whatsapp.models import InboundWebhook


class Command(BaseCommand):
    help = "Repair geolocations, missed calls and group classification from Wazzup webhooks."

    def add_arguments(self, parser):
        parser.add_argument("--apply", action="store_true")

    @transaction.atomic
    def handle(self, *args, **options):
        events = InboundWebhook.objects.filter(
            type_webhook="wazzup.message",
            status=InboundWebhook.PROCESSED,
            payload__data__type__in=["geo", "missing_call"],
        ).values_list("instance_id", "payload__data")
        counts = {"location": 0, "call": 0}
        for instance_id, data in events.iterator():
            if not data.get("messageId"):
                continue
            message = (
                Message.objects.select_for_update(of=("self",))
                .filter(
                    conversation__instance_id=instance_id,
                    provider_message_id=data["messageId"],
                    deleted_at__isnull=True,
                    edited_at__isnull=True,
                    text="",
                )
                .first()
            )
            if message is None:
                continue
            payload = message.payload
            if message.type == "location" and data["type"] == "geo":
                text = str(data.get("text") or "")
                coordinates = wazzup_coordinates(text)
                if coordinates is None or payload.get("latitude") is not None:
                    continue
                payload = {**payload, "latitude": coordinates[0], "longitude": coordinates[1]}
            elif message.type == "call" and data["type"] == "missing_call":
                text = "Пропущенный звонок"
                payload = {**payload, "call_status": "missed"}
            else:
                continue
            counts[message.type] += 1
            if options["apply"]:
                message.text = text
                message.payload = payload
                message.save(update_fields=["text", "payload", "updated_at"])
        group_events = set(
            InboundWebhook.objects.filter(
                type_webhook="wazzup.message",
                status=InboundWebhook.PROCESSED,
                payload__data__chatType="whatsgroup",
            ).values_list("instance_id", "payload__data__chatId")
        )
        groups = 0
        for instance_id, chat_id in group_events:
            group = (
                Conversation.objects.select_for_update(of=("self",))
                .filter(instance_id=instance_id, wa_chat_id=chat_id, kind="private")
                .first()
            )
            if group is None:
                continue
            groups += 1
            if options["apply"]:
                group.kind = "group"
                group.contact = None
                group.save(update_fields=["kind", "contact", "updated_at"])
        mode = "Updated" if options["apply"] else "Would update"
        self.stdout.write(
            f"{mode}: locations={counts['location']}, missed_calls={counts['call']}, groups={groups}"
        )
