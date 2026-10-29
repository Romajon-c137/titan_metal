from __future__ import annotations

import os
import re
import shutil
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
    staging_path = outgoing / f".{filename}.tmp"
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
        # PBX_TMP_SPOOL and PBX_OUTGOING_SPOOL may be separate Docker mounts.
        # Copy to a non-.call staging file on the target filesystem first,
        # then publish atomically so Asterisk never reads a partial call file.
        with temp_path.open("rb") as source, staging_path.open("xb") as target:
            shutil.copyfileobj(source, target)
            target.flush()
            os.fsync(target.fileno())
        staging_path.chmod(0o660)
        os.replace(staging_path, outgoing_path)
        temp_path.unlink()
    except Exception:
        temp_path.unlink(missing_ok=True)
        staging_path.unlink(missing_ok=True)
        raise
    return call_id
