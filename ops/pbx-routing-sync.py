#!/usr/bin/python3
"""Synchronize active CRM order assignments into Asterisk AstDB."""

from __future__ import annotations

import json
import os
import re
import subprocess
import tempfile
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

STATE_PATH = Path("/var/lib/titan-pbx-sync/routes.json")
CRM_URL = "http://127.0.0.1:8010/internal/pbx/routes"
PHONE_RE = re.compile(r"^[0-9]{7,15}$")
EXTENSION_RE = re.compile(r"^(20[1-9]|210)$")


def fetch_routes() -> dict[str, str]:
    query = urlencode({"organization_slug": os.environ["PBX_ORGANIZATION_SLUG"]})
    request = Request(
        f"{CRM_URL}?{query}",
        headers={
            "X-PBX-Import-Token": os.environ["PBX_IMPORT_TOKEN"],
            "X-Forwarded-Proto": "https",
        },
    )
    with urlopen(request, timeout=10) as response:
        payload = json.load(response)
    routes: dict[str, str] = {}
    for route in payload.get("routes", []):
        phone = str(route.get("phone", ""))
        extension = str(route.get("extension", ""))
        if not PHONE_RE.fullmatch(phone) or not EXTENSION_RE.fullmatch(extension):
            raise RuntimeError("CRM returned an invalid PBX route")
        if phone in routes and routes[phone] != extension:
            raise RuntimeError("CRM returned conflicting PBX routes")
        routes[phone] = extension
    return routes


def load_state() -> dict[str, str]:
    try:
        payload = json.loads(STATE_PATH.read_text(encoding="utf-8"))
    except FileNotFoundError:
        return {}
    if not isinstance(payload, dict):
        raise RuntimeError("PBX route state is corrupt")
    return {str(phone): str(extension) for phone, extension in payload.items()}


def asterisk_database(action: str, family: str, key: str, value: str | None = None) -> None:
    if action not in {"put", "del"} or family not in {"STICKY", "STICKY_MANUAL"}:
        raise ValueError("unsupported AstDB operation")
    command = f"database {action} {family} {key}"
    if value is not None:
        command += f" {value}"
    subprocess.run(
        ["/usr/sbin/asterisk", "-rx", command],
        check=True,
        capture_output=True,
        text=True,
        timeout=10,
    )


def save_state(routes: dict[str, str]) -> None:
    STATE_PATH.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=STATE_PATH.parent, delete=False
    ) as temporary:
        json.dump(routes, temporary, sort_keys=True)
        temporary_path = Path(temporary.name)
    temporary_path.chmod(0o600)
    temporary_path.replace(STATE_PATH)


def synchronize(desired: dict[str, str], previous: dict[str, str]) -> None:
    for phone in sorted(previous.keys() - desired.keys()):
        asterisk_database("del", "STICKY_MANUAL", phone)
        asterisk_database("del", "STICKY", phone)
    for phone, extension in sorted(desired.items()):
        if previous.get(phone) != extension:
            # Learned routes must never override or reappear after an order transfer.
            asterisk_database("del", "STICKY", phone)
            asterisk_database("put", "STICKY_MANUAL", phone, extension)
    save_state(desired)


def main() -> None:
    synchronize(fetch_routes(), load_state())


if __name__ == "__main__":
    main()
