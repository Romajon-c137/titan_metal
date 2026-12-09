import json
import re
from datetime import datetime, time, timedelta
from difflib import SequenceMatcher

import httpx
from django.core.serializers.json import DjangoJSONEncoder
from django.db.models import Count, Q, Sum
from django.utils import timezone
from rest_framework import serializers

from apps.accounts.models import User
from apps.orders.enums import OrderStatus
from apps.orders.selectors import visible_orders

from .assistant import BISHKEK, _groq_choice, _groq_text, _provider_error
from .assistant_measurements import sum_described_lengths
from .assistant_records import RECORD_TOOL, read_records
from .errors import DomainError


ORDER_COUNT_QUESTION = re.compile(r"\bсколько\b.*\bзаказ\w*", re.IGNORECASE)
ORDERS_IN_PROGRESS_QUESTION = re.compile(
    r"\s*сколько\s+(?:сейчас\s+)?заказов\s+(?:сейчас\s+)?в\s+работе[?.!\s]*",
    re.IGNORECASE,
)
NAME_TRANSLITERATION = str.maketrans({
    "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ё": "yo",
    "ж": "j", "з": "z", "и": "i", "й": "y", "к": "k", "л": "l", "м": "m",
    "н": "n", "о": "o", "п": "p", "р": "r", "с": "s", "т": "t", "у": "u",
    "ф": "f", "х": "x", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "sh", "ъ": "",
    "ы": "i", "ь": "", "э": "e", "ю": "yu", "я": "ya", "ў": "o", "қ": "q",
    "ғ": "g", "ҳ": "h", "‘": "", "’": "", "ʻ": "", "'": "",
})


ORDER_TOOL = {
    "type": "function",
    "function": {
        "name": "read_crm_orders",
        "description": (
            "Прочитать реальные заказы CRM, их количество по статусам и суммы в сомах, "
            "найти заказ по номеру, названию, клиенту или имени сотрудника. Даты по Бишкеку включительно. "
            "Для завершённых за период используй status=completed и date_field=completed_at. "
            "Для чтения описаний укажи detail=true, для общего метража укажи meters=true. "
            "Метраж считается сервером по всей выборке: из поля заказа или его описания."
        ),
        "parameters": {
            "type": "object",
            "properties": {
                "number": {"type": "integer", "minimum": 1},
                "query": {"type": "string", "description": "Фрагмент названия заказа"},
                "staff": {"type": "string", "description": "Имя или фамилия сотрудника, например Оятилло"},
                "staff_role": {"type": "string", "enum": ["assignee", "creator"],
                               "description": "По умолчанию исполнитель. creator — кто создал заказ"},
                "client": {"type": "string", "description": "Имя клиента"},
                "meters": {"type": "boolean"},
                "offset": {"type": "integer", "minimum": 0},
                "status": {"type": "string", "enum": list(OrderStatus.values)},
                "start": {"type": "string", "description": "Начальная дата YYYY-MM-DD"},
                "end": {"type": "string", "description": "Конечная дата YYYY-MM-DD"},
                "date_field": {"type": "string", "enum": ["created_at", "completed_at"]},
                "detail": {"type": "boolean"},
            },
            "additionalProperties": False,
        },
    },
}


class OrderQuery(serializers.Serializer):
    number = serializers.IntegerField(min_value=1, max_value=2**63 - 1, required=False)
    query = serializers.CharField(max_length=120, required=False)
    status = serializers.ChoiceField(choices=OrderStatus.values, required=False)
    start = serializers.DateField(required=False)
    end = serializers.DateField(required=False)
    date_field = serializers.ChoiceField(choices=["created_at", "completed_at"], default="created_at")
    detail = serializers.BooleanField(default=False)
    staff = serializers.CharField(max_length=120, required=False)
    staff_role = serializers.ChoiceField(choices=["assignee", "creator"], default="assignee")
    client = serializers.CharField(max_length=120, required=False)
    meters = serializers.BooleanField(default=False)
    offset = serializers.IntegerField(min_value=0, max_value=10000, default=0)

    def validate(self, data):
        start, end = data.get("start"), data.get("end")
        if end and (end.year >= 9999 or (start and start > end)):
            raise serializers.ValidationError("Некорректный период")
        return data


def _staff_matches(user, name):
    staff = User.objects.filter(organization_id=user.organization_id).exclude(full_name="")
    matches = list(staff.filter(full_name__icontains=name).order_by("full_name").values("id", "full_name")[:11])
    if matches or len(name) < 5:
        return matches

    normalized = name.casefold().translate(NAME_TRANSLITERATION)
    candidates = []
    for person in staff.values("id", "full_name"):
        name_parts = person["full_name"].casefold().translate(NAME_TRANSLITERATION).split()
        score = max((SequenceMatcher(None, normalized, part).ratio() for part in name_parts), default=0)
        if score >= .70:
            candidates.append((score, person))
    candidates.sort(key=lambda item: item[0], reverse=True)
    if candidates and (len(candidates) == 1 or candidates[0][0] - candidates[1][0] >= .15):
        return [candidates[0][1]]
    return [person for _, person in candidates[:11]]


def read_orders(user, arguments):
    params = OrderQuery(data=arguments)
    if not params.is_valid():
        return {"error": "Уточните номер, статус или период запроса."}

    filters = params.validated_data
    orders = visible_orders(user)
    for key in ("number", "status"):
        if key in filters:
            orders = orders.filter(**{key: filters[key]})
    if "query" in filters:
        orders = orders.filter(title__icontains=filters["query"])
    if "staff" in filters:
        matches = _staff_matches(user, filters["staff"])
        if len(matches) != 1:
            return {"staff_matches": [match["full_name"] for match in matches[:10]],
                    "error": "Уточните сотрудника" if matches else "Сотрудник не найден"}
        field = "assignee_id" if filters["staff_role"] == "assignee" else "created_by_id"
        orders = orders.filter(**{field: matches[0]["id"]})
        filters["staff"] = matches[0]["full_name"]
    if "client" in filters:
        orders = orders.filter(contact__organization_id=user.organization_id,
                               contact__display_name__icontains=filters["client"])
    date_field = filters["date_field"]
    if "start" in filters:
        orders = orders.filter(**{
            f"{date_field}__gte": datetime.combine(filters["start"], time.min, BISHKEK),
        })
    if "end" in filters:
        orders = orders.filter(**{
            f"{date_field}__lt": datetime.combine(filters["end"] + timedelta(days=1), time.min, BISHKEK),
        })

    groups = list(orders.order_by().values("status").annotate(
        count=Count("id"), order_amount=Sum("total_amount", default=0),
        completed_amount=Sum("final_amount", filter=Q(status=OrderStatus.COMPLETED), default=0),
        completed_without_amount=Count("id", filter=Q(status=OrderStatus.COMPLETED, final_amount__isnull=True)),
    ))
    for group in groups:
        group["status"] = OrderStatus(group["status"]).label
    count = sum(group["count"] for group in groups)
    result = {"count": count, "by_status": groups, "filters": filters, "currency": "KGS"}
    if filters["meters"]:
        result["measurements"] = sum_described_lengths(orders.order_by("number"))
    if "number" in filters or filters["detail"]:
        offset = filters["offset"]
        limit = 5
        rows = list(orders.order_by(f"-{date_field}", "-id").values(
            "number", "status", "title", "description", "length_meters", "created_at", "completed_at",
            "total_amount", "final_amount", "assignee__full_name",
        )[offset:offset + limit])
        for row in rows:
            row["status"] = OrderStatus(row["status"]).label
            description = row["description"]
            row["description"] = description[:1500]
            if len(description) > 1500:
                row["description_truncated"] = True
            for field in ("created_at", "completed_at"):
                if row[field]:
                    row[field] = row[field].astimezone(BISHKEK).isoformat()
        result["orders"] = rows
        if offset + limit < count:
            result["next_offset"] = offset + limit
    return result


def answer_with_crm(user, instructions, context):
    question = context[-1]["content"]
    if ORDERS_IN_PROGRESS_QUESTION.fullmatch(question):
        result = read_orders(user, {"status": OrderStatus.IN_PROGRESS})
        return f"По всей организации в работе — **{result['count']}**."

    today = timezone.localdate(timezone=BISHKEK).isoformat()
    messages = [{"role": "system", "content": f"{instructions}\nДата в Бишкеке: {today}."}, *context]
    handlers = {"read_crm_orders": read_orders, "read_crm_records": read_records}
    for attempt in range(2):
        payload = {"messages": messages, "tools": [ORDER_TOOL, RECORD_TOOL],
                   "parallel_tool_calls": False}
        if attempt == 0 and ORDER_COUNT_QUESTION.search(question):
            payload["tool_choice"] = {"type": "function", "function": {"name": "read_crm_orders"}}
        try:
            choice = _groq_choice(payload, timeout=14)
        except DomainError as exc:
            cause = exc.__cause__
            if attempt and isinstance(cause, httpx.HTTPStatusError) and cause.response.status_code == 400:
                break
            raise
        if choice.get("finish_reason") != "tool_calls":
            return _groq_text(choice)

        try:
            assistant = choice["message"]
            call, = assistant["tool_calls"]
            function = call["function"]
            arguments = json.loads(function["arguments"])
            handler = handlers[function["name"]]
            if not isinstance(arguments, dict):
                raise ValueError("Invalid CRM query")
        except (ValueError, KeyError, TypeError) as exc:
            raise _provider_error() from exc

        messages.extend([
            {"role": "assistant", "content": assistant.get("content"), "tool_calls": [call]},
            {"role": "tool", "tool_call_id": call["id"],
             "content": json.dumps(handler(user, arguments), cls=DjangoJSONEncoder, ensure_ascii=False)},
        ])
    return _groq_text(_groq_choice({"messages": messages}, timeout=14))
