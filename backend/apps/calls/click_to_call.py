from __future__ import annotations

import os
import re
import uuid
from pathlib import Path

from django.conf import settings


EXTENSION_RE = re.compile(r"^[0-9]{2,8}$")
PHONE_RE = re.compile(r"^[0-9]{7,15}$")


def enqueue_callback(*, extension: str, phone: str) -> str:
    extension = extension.strip()
    phone = "".join(character for character in phone if character.isdigit())
    if not EXTENSION_RE.fullmatch(extension):
        raise ValueError("invalid employee extension")
    if not PHONE_RE.fullmatch(phone):
        raise ValueError("invalid client phone")

    outgoing = Path(settings.PBX_OUTGOING_SPOOL).resolve()
    temporary = Path(settings.PBX_TMP_SPOOL).resolve()
    if not outgoing.is_dir() or not temporary.is_dir():
        raise RuntimeError("Asterisk outgoing spool is unavailable")

    call_id = uuid.uuid4().hex
    filename = f"crm-{call_id}.call"
    temp_path = temporary / filename
    outgoing_path = outgoing / filename
    content = "\n".join(
        (
            f"Channel: PJSIP/{extension}",
            "CallerID: CRM Client <600>",
            "MaxRetries: 0",
            "RetryTime: 60",
            "WaitTime: 30",
            "Context: from-internal",
            f"Extension: {phone}",
            "Priority: 1",
            "AlwaysDelete: yes",
            "",
        )
    )
    descriptor = os.open(temp_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o660)
    try:
        with os.fdopen(descriptor, "w", encoding="ascii") as stream:
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temp_path, outgoing_path)
    except Exception:
        temp_path.unlink(missing_ok=True)
        raise
    return call_id
