#!/usr/bin/env python3
"""Clone a contiguous FreePBX Bulk Handler extension range safely."""

from __future__ import annotations

import argparse
import csv
import re
import secrets
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("credentials", type=Path)
    parser.add_argument("--source-start", type=int, required=True)
    parser.add_argument("--target-start", type=int, required=True)
    parser.add_argument("--count", type=int, required=True)
    args = parser.parse_args()

    with args.source.open(newline="", encoding="utf-8-sig") as source:
        reader = csv.DictReader(source)
        if not reader.fieldnames or "extension" not in reader.fieldnames:
            raise SystemExit("Bulk Handler export has no extension column")
        rows = {row["extension"]: row for row in reader}

    output_rows: list[dict[str, str]] = []
    credential_rows: list[dict[str, str]] = []
    for offset in range(args.count):
        old = str(args.source_start + offset)
        new = str(args.target_start + offset)
        if old not in rows:
            raise SystemExit(f"Source extension {old} is missing")
        row = {
            key: re.sub(rf"(?<!\d){re.escape(old)}(?!\d)", new, value or "")
            for key, value in rows[old].items()
        }
        password = secrets.token_hex(16)
        row["extension"] = new
        row["id"] = new
        row["user"] = new
        row["name"] = f"Employee {new}"
        row["description"] = f"Employee {new}"
        row["secret"] = password
        output_rows.append(row)
        credential_rows.append({"extension": new, "sip_password": password})

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="", encoding="utf-8") as output:
        writer = csv.DictWriter(output, fieldnames=reader.fieldnames)
        writer.writeheader()
        writer.writerows(output_rows)
    with args.credentials.open("w", newline="", encoding="utf-8") as output:
        writer = csv.DictWriter(output, fieldnames=("extension", "sip_password"))
        writer.writeheader()
        writer.writerows(credential_rows)
    args.output.chmod(0o600)
    args.credentials.chmod(0o600)


if __name__ == "__main__":
    main()
