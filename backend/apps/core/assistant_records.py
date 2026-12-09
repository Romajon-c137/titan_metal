from datetime import datetime, time, timedelta

from django.db.models import Count, Q
from django.utils import timezone
from rest_framework import serializers

from apps.accounts.models import User
from apps.calls.models import Call
from apps.contacts.models import Contact
from apps.conversations.policy import visible_conversations
from apps.conversations.selectors import messages_for
from apps.orders.models import OrderRequest

from .assistant import BISHKEK


RECORD_TOOL = {
    "type": "function",
    "function": {
        "name": "read_crm_records",
        "description": (
            "Читать справочники сотрудников и клиентов, переписки, текст сообщений, звонки и запросы. "
            "Для messages сначала найди ID диалога через chats. Даты включительные по Бишкеку. "
            "Возвращает точное число записей и страницу до 8 строк (detail=false для одного счётчика)."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "dataset": {"type": "string", "enum": [
                    "staff", "clients", "chats", "messages", "calls", "requests",
                ]},
                "query": {"type": "string", "description": "Имя, телефон клиента или текст для поиска"},
                "status": {"type": "string", "description": "Статус для calls или requests"},
                "conversation_id": {"type": "integer"},
                "order_number": {"type": "integer", "description": "Номер заказа для requests"},
                "start": {"type": "string", "description": "Дата YYYY-MM-DD"},
                "end": {"type": "string", "description": "Дата YYYY-MM-DD"},
                "offset": {"type": "integer", "minimum": 0},
                "detail": {"type": "boolean"},
            },
            "required": ["dataset"],
            "additionalProperties": False,
        },
    },
}


class RecordQuery(serializers.Serializer):
    dataset = serializers.ChoiceField(choices=RECORD_TOOL["function"]["parameters"]["properties"]["dataset"]["enum"])
    query = serializers.CharField(max_length=120, required=False)
    status = serializers.CharField(max_length=24, required=False)
    conversation_id = serializers.IntegerField(min_value=1, max_value=2**63 - 1, required=False)
    order_number = serializers.IntegerField(min_value=1, max_value=2**63 - 1, required=False)
    start = serializers.DateField(required=False)
    end = serializers.DateField(required=False)
    offset = serializers.IntegerField(min_value=0, max_value=10000, default=0)
    detail = serializers.BooleanField(default=True)

    def validate(self, data):
        dataset = data["dataset"]
        start, end = data.get("start"), data.get("end")
        if end and (end.year >= 9999 or (start and start > end)):
            raise serializers.ValidationError("Некорректный период")
        if dataset == "messages" and "conversation_id" not in data:
            raise serializers.ValidationError("Сначала найдите переписку")
        if ("status" in data and dataset not in {"calls", "requests"}
                or "order_number" in data and dataset != "requests"):
            raise serializers.ValidationError("Фильтр не подходит для этого раздела")
        return data


def read_records(user, arguments):
    params = RecordQuery(data=arguments)
    if not params.is_valid():
        return {"error": params.errors}
    filters = params.validated_data
    org = user.organization_id
    dataset = filters["dataset"]
    date_field = "created_at"
    if dataset == "staff":
        rows = User.objects.filter(organization_id=org)
        fields = ("id", "full_name", "position", "work_group", "role", "is_active")
        search_fields = ("full_name", "position")
    elif dataset == "clients":
        rows = Contact.objects.filter(organization_id=org)
        fields = ("id", "display_name", "note", "created_at")
        search_fields = ("display_name", "phones__e164")
    elif dataset == "chats":
        rows = visible_conversations(user)
        fields = ("id", "title", "contact__display_name", "last_message_at", "is_archived")
        search_fields = ("title", "contact__display_name", "wa_chat_id")
        date_field = "last_message_at"
    elif dataset == "messages":
        conversation_id = filters["conversation_id"]
        if not visible_conversations(user).filter(pk=conversation_id).exists():
            return {"error": "Переписка не найдена"}
        rows = messages_for(user, conversation_id).filter(organization_id=org, deleted_at__isnull=True)
        fields = ("id", "direction", "text", "type", "provider_timestamp")
        search_fields = ("text",)
        date_field = "provider_timestamp"
    elif dataset == "calls":
        rows = Call.objects.filter(organization_id=org)
        fields = ("id", "started_at", "direction", "status", "duration", "billsec",
                  "employee__full_name", "contact__display_name")
        search_fields = ("employee__full_name", "contact__display_name", "client_phone")
        date_field = "started_at"
    else:
        rows = OrderRequest.objects.filter(organization_id=org, order__organization_id=org)
        fields = ("id", "order__number", "kind", "status", "comment", "resolution_comment",
                  "author__full_name", "created_at")
        search_fields = ("author__full_name", "comment")
        if "order_number" in filters:
            rows = rows.filter(order__number=filters["order_number"])

    if query := filters.get("query"):
        search = Q()
        for field in search_fields:
            search |= Q(**{f"{field}__icontains": query})
        rows = rows.filter(search).distinct()
    if status := filters.get("status"):
        rows = rows.filter(status=status)
    if start := filters.get("start"):
        rows = rows.filter(**{f"{date_field}__gte": datetime.combine(start, time.min, BISHKEK)})
    if end := filters.get("end"):
        rows = rows.filter(**{f"{date_field}__lt": datetime.combine(end + timedelta(days=1), time.min, BISHKEK)})

    count = rows.count()
    result = {"dataset": dataset, "count": count}
    if dataset in {"calls", "requests"}:
        result["by_status"] = list(rows.order_by().values("status").annotate(count=Count("pk", distinct=True)))
    if filters["detail"]:
        offset = filters["offset"]
        limit = 5 if dataset in {"messages", "requests"} else 8
        result["records"] = list(rows.order_by(f"-{date_field}", "-pk").values(*fields)[offset:offset + limit])
        for record in result["records"]:
            for field in fields:
                value = record[field]
                if isinstance(value, datetime):
                    record[field] = timezone.localtime(value, BISHKEK).isoformat()
                elif field in {"text", "note", "comment", "resolution_comment"} and len(value or "") > 800:
                    record[field] = value[:800]
                    record["truncated"] = True
        if offset + limit < count:
            result["next_offset"] = offset + limit
    return result
