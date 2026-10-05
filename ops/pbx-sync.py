#!/usr/bin/python3
"""Read-only FreePBX CDR synchronizer for Titan Metal.

The query is fixed; no request or CRM user input reaches MariaDB or a shell.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import tempfile
from pathlib import Path
from urllib.request import Request, urlopen

FIELDS = (
    "calldate", "src", "dst", "dcontext", "dstchannel", "duration", "billsec",
    "disposition", "uniqueid", "linkedid", "recordingfile", "cnum",
    "outbound_cnum", "dst_cnam", "sequence",
)
STATE_PATH = Path("/var/lib/titan-pbx-sync/cursor.json")


def query_rows(days: int) -> list[dict[str, str]]:
    # The saved cursor is an operational checkpoint, while the fixed rolling
    # window deliberately re-reads recent CDRs. FreePBX can finish a linked call
    # or attach its recording after the first row was written, so a strict
    # `greater than cursor` query would permanently keep an incomplete call.
    sql = (
        "SELECT DATE_FORMAT(calldate,'%Y-%m-%d %H:%i:%s'),src,dst,dcontext,dstchannel,"
        "duration,billsec,disposition,uniqueid,linkedid,recordingfile,cnum,outbound_cnum,"
        "dst_cnam,sequence FROM asteriskcdrdb.cdr WHERE calldate >= NOW()-INTERVAL "
        + str(days)
        + " DAY"
        + " ORDER BY calldate ASC,sequence ASC,uniqueid ASC LIMIT 5000"
    )
    completed = subprocess.run(
        [
            "/usr/bin/mysql",
            "--defaults-extra-file=/etc/titan-pbx/cdr.cnf",
            "--batch",
            "--raw",
            "--skip-column-names",
            "-e",
            sql,
        ],
        check=True,
        capture_output=True,
        text=True,
        timeout=45,
    )
    rows = []
    for line in completed.stdout.splitlines():
        values = line.split("\t")
        if len(values) == len(FIELDS):
            rows.append(dict(zip(FIELDS, values, strict=True)))
    return rows


def save_cursor(row: dict[str, str]) -> None:
    STATE_PATH.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    payload = {
        "calldate": row["calldate"],
        "sequence": int(row["sequence"] or 0),
        "uniqueid": row["uniqueid"],
    }
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir=STATE_PATH.parent, delete=False
    ) as temporary:
        json.dump(payload, temporary)
        temporary_path = Path(temporary.name)
    temporary_path.chmod(0o600)
    temporary_path.replace(STATE_PATH)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--days", type=int, default=1)
    args = parser.parse_args()
    if not 1 <= args.days <= 365:
        raise SystemExit("days must be between 1 and 365")
    token = os.environ["PBX_IMPORT_TOKEN"]
    organization_slug = os.environ["PBX_ORGANIZATION_SLUG"]
    rows = query_rows(args.days)
    if not rows:
        return
    body = json.dumps(
        {"organization_slug": organization_slug, "rows": rows},
        ensure_ascii=False,
    ).encode("utf-8")
    request = Request(
        "http://127.0.0.1:8010/internal/pbx/calls/import",
        data=body,
        method="POST",
        headers={
            "Content-Type": "application/json",
            "X-PBX-Import-Token": token,
            # The request stays on the loopback HTTP socket. This header tells
            # Django it represents the HTTPS-only internal service boundary and
            # prevents SECURE_SSL_REDIRECT from redirecting to TLS on port 8010.
            "X-Forwarded-Proto": "https",
        },
    )
    with urlopen(request, timeout=60) as response:
        if response.status != 200:
            raise RuntimeError(f"CRM import returned HTTP {response.status}")
    save_cursor(rows[-1])


if __name__ == "__main__":
    main()
