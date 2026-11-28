from __future__ import annotations

import re
from collections import defaultdict
from datetime import datetime
from pathlib import Path
from zoneinfo import ZoneInfo

from django.conf import settings
from django.db import transaction
from django.utils import timezone
from django.utils.dateparse import parse_datetime

from apps.accounts.models import Organization, User
from apps.contacts.models import ContactPhone

from .models import Call

EMPLOYEE_RE = re.compile(r"^(20[1-9]|210)$")
INBOUND_CONTEXTS = {
    "sticky-inbound",
    "sticky-agent",
    "from-megacom-sticky",
    "from-pstn",
    "from-trunk",
    "ext-group",
}


def is_employee(value: str) -> bool:
    return bool(EMPLOYEE_RE.fullmatch(value.strip()))


def normalize_client_phone(value: str) -> str:
    digits = "".join(character for character in value if character.isdigit())
    if len(digits) == 10 and digits.startswith("0"):
        digits = "996" + digits[1:]
    elif len(digits) == 9:
        digits = "996" + digits
    return digits if 7 <= len(digits) <= 15 else ""


def _external_number(rows: list[dict]) -> str:
    for row in rows:
        for field in ("cnum", "src", "outbound_cnum", "dst"):
            value = str(row.get(field) or "").strip()
            if value and not is_employee(value) and value.lower() not in {
                "s",
                "unknown",
                "anonymous",
            }:
                return value
    return ""


def _answered_employee(rows: list[dict]) -> str:
    for row in rows:
        destination = str(row.get("dst") or "").strip()
        if str(row.get("disposition") or "").upper() == "ANSWERED" and is_employee(destination):
            return destination
    for row in rows:
        match = re.search(r"PJSIP/(20[1-9]|210)(?:-|$)", str(row.get("dstchannel") or ""))
        if match:
            return match.group(1)
    return ""


def _recording_path(first: dict, rows: list[dict]) -> str:
    root = Path(settings.PBX_RECORDINGS_ROOT).resolve()
    started = _started_at(first)
    for row in rows:
        filename = str(row.get("recordingfile") or "").strip()
        if not filename or Path(filename).name != filename:
            continue
        relative = Path(started.strftime("%Y/%m/%d"), filename)
        candidate = (root / relative).resolve()
        if candidate.is_relative_to(root) and candidate.is_file():
            return relative.as_posix()
    return ""


def _started_at(row: dict) -> datetime:
    raw = str(row.get("calldate") or "")
    parsed = parse_datetime(raw.replace(" ", "T", 1))
    if parsed is None:
        parsed = datetime.strptime(raw, "%Y-%m-%d %H:%M:%S")
    if timezone.is_naive(parsed):
        # FreePBX stores CDR `calldate` without an offset in the PBX local
        # timezone. It must not be interpreted using Django's UTC timezone.
        return timezone.make_aware(parsed, ZoneInfo(settings.PBX_TIME_ZONE))
    return parsed


def aggregate_rows(rows: list[dict]) -> list[dict]:
    groups: dict[str, list[dict]] = defaultdict(list)
    for row in rows:
        linkedid = str(row.get("linkedid") or "").strip()
        uniqueid = str(row.get("uniqueid") or "").strip()
        if linkedid or uniqueid:
            groups[linkedid or uniqueid].append(row)

    result = []
    for linkedid, group in groups.items():
        group.sort(key=lambda row: (str(row.get("calldate") or ""), int(row.get("sequence") or 0)))
        employee_source = next(
            (str(row.get("src") or "").strip() for row in group if is_employee(str(row.get("src") or ""))),
            "",
        )
        employee_destination = next(
            (str(row.get("dst") or "").strip() for row in group if is_employee(str(row.get("dst") or ""))),
            "",
        )
        inbound = any(str(row.get("dcontext") or "") in INBOUND_CONTEXTS for row in group)
        external_destination = next(
            (
                str(row.get("dst") or "").strip()
                for row in group
                if is_employee(str(row.get("src") or ""))
                and str(row.get("dst") or "").strip()
                and not is_employee(str(row.get("dst") or ""))
                and str(row.get("dst") or "").lower() not in {"s", "unknown"}
            ),
            "",
        )
        answered_employee = _answered_employee(group)
        external = _external_number(group)
        if inbound:
            direction, source, destination = "incoming", external, answered_employee or "600"
            client_phone, extension = normalize_client_phone(external), answered_employee
        elif external_destination:
            direction, source, destination = "outgoing", employee_source, external_destination
            client_phone, extension = normalize_client_phone(external_destination), employee_source
        elif employee_source and employee_destination:
            direction, source, destination = "internal", employee_source, employee_destination
            client_phone, extension = "", answered_employee or employee_source
        else:
            continue

        dispositions = {str(row.get("disposition") or "").upper() for row in group}
        status = (
            "answered"
            if "ANSWERED" in dispositions
            else "busy"
            if "BUSY" in dispositions
            else "failed"
            if dispositions and dispositions <= {"FAILED", "CONGESTION"}
            else "missed"
        )
        result.append(
            {
                "pbx_linkedid": linkedid,
                "started_at": _started_at(group[0]),
                "direction": direction,
                "status": status,
                "source": source,
                "destination": destination,
                "client_phone": client_phone,
                "employee_extension": extension,
                "duration": max(int(row.get("duration") or 0) for row in group),
                "billsec": max(int(row.get("billsec") or 0) for row in group),
                "recording_relative_path": _recording_path(group[0], group),
            }
        )
    return result


@transaction.atomic
def import_cdr_rows(*, organization: Organization, rows: list[dict]) -> int:
    imported = 0
    for item in aggregate_rows(rows):
        extension = item["employee_extension"]
        employee = (
            User.objects.filter(
                organization=organization, is_active=True, pbx_extension=extension
            ).first()
            if extension
            else None
        )
        contact_phone = (
            ContactPhone.objects.filter(
                organization=organization, e164=f"+{item['client_phone']}"
            )
            .select_related("contact")
            .first()
            if item["client_phone"]
            else None
        )
        Call.objects.update_or_create(
            organization=organization,
            pbx_linkedid=item.pop("pbx_linkedid"),
            defaults={
                **item,
                "employee": employee,
                "contact": contact_phone.contact if contact_phone else None,
            },
        )
        imported += 1
    return imported

