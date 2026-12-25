#!/usr/bin/env python3
"""Read-only loopback fixture for the V234 History XCUITests."""

import argparse
import base64
from datetime import date, datetime, time, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import unicodedata
from urllib.parse import parse_qs, urlsplit
from zoneinfo import ZoneInfo


EMAIL = "financial-20261208@example.test"
PRINCIPAL = "c44872de-0af0-42fd-90ad-507a82c8f197"
ACCOUNT = "9ec6938e-d28f-4b88-839f-99cd2a335aff"
ORIGINAL = "3d515426-8bdc-4845-963b-f7fc41598719"
HISTORY = f"/mvp/account/{ACCOUNT}/history"
ZONE = ZoneInfo("America/Sao_Paulo")
COVERAGE = "2026-11-18T11:00:00Z"
ORIGINAL_STAMP = "2026-11-22T12:30:00Z"
TODAY = date.fromisoformat(os.environ.get("LENVER_HISTORY_FIXTURE_DAY") or datetime.now(ZONE).date().isoformat())
TOMORROW = TODAY + timedelta(days=1)
ACCESS = "fixture." + base64.urlsafe_b64encode(
    json.dumps({"sid": PRINCIPAL, "sub": PRINCIPAL, "email": EMAIL}).encode()
).decode().rstrip("=") + ".fixture"


def utc_stamp(day, clock_time):
    return datetime.combine(day, clock_time, ZONE).astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def movement(identifier, kind, cents, description, occurred_at, created_at=None):
    return {
        "id": identifier, "accountId": ACCOUNT, "currency": "BRL", "type": kind,
        "amountMinor": str(cents), "description": description, "coverage": "covered",
        "occurredAt": occurred_at, "createdAt": created_at or occurred_at,
    }


# The synthetic snapshot extends just beyond the simulator's current civil day.
# The two midnight-side entries share the same UTC day but have different civil days.
ENTRIES = [
    movement("d2340000-0000-4000-8000-000000000001", "expense", 1100, "Padaria Amanhã",
             utc_stamp(TOMORROW, time.min)),
    movement("d2340000-0000-4000-8000-000000000002", "expense", 1000, "Pádaria   Limite",
             utc_stamp(TODAY, time(23, 59, 59))),
    movement("d2340000-0000-4000-8000-000000000003", "income", 3000, "Padaria Estorno",
             utc_stamp(TODAY, time(12))),
    movement("d2340000-0000-4000-8000-000000000004", "expense", 900, "Farmácia Hoje",
             utc_stamp(TODAY, time.min)),
    movement(ORIGINAL, "expense", 5500, "Padaria V234", ORIGINAL_STAMP),
]
SUMMARY = {
    "principalId": PRINCIPAL,
    "account": {"id": ACCOUNT, "name": "Conta sintética", "currency": "BRL", "createdAt": COVERAGE},
    "legacyAccounts": [], "status": "available", "revision": "6", "baseSuspended": False,
    "balanceMinor": str(90000 + sum(
        int(entry["amountMinor"]) * (1 if entry["type"] == "income" else -1) for entry in ENTRIES
    )),
    "base": {"baseMinor": "90000", "coverageStart": COVERAGE, "referenceZone": ZONE.key},
    "asOf": ENTRIES[0]["createdAt"],
}


def search_key(text):
    decomposed = unicodedata.normalize("NFKD", " ".join(text.split())).casefold()
    return "".join(char for char in decomposed if not unicodedata.combining(char))


def history_entries(query):
    search = search_key(query.get("search", [""])[0])
    movement_type = query.get("type", [None])[0]
    first, last = (date.fromisoformat(query[key][0]) if key in query else None
                   for key in ("startDate", "endDate"))
    if (first and last and first > last) or movement_type not in {None, "income", "expense"}:
        raise ValueError("Invalid history filters")
    entries = []
    for entry in ENTRIES:
        day = datetime.fromisoformat(entry["occurredAt"].replace("Z", "+00:00")).astimezone(ZONE).date()
        if ((first is None or day >= first) and (last is None or day <= last)
                and (movement_type is None or movement_type == entry["type"])
                and search in search_key(entry["description"])):
            entries.append(entry)
    return entries


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body=None):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        location = urlsplit(self.path)
        path = location.path.lower()
        if self.headers.get("Authorization") != f"Bearer {ACCESS}":
            return self.reply(401)
        if path == "/v1/auth/session":
            return self.reply(200, {"email": EMAIL, "passwordVerified": True, "hasPassword": True,
                                    "hasApple": False, "financialAccess": True, "authMethod": "password"})
        if path == "/mvp/account":
            return self.reply(200, SUMMARY)
        if path in ("/mvp/intents/pending", "/mvp/ofx-imports/intents"):
            return self.reply(200, {"intents": []})
        if path == HISTORY:
            try:
                entries = history_entries(parse_qs(location.query))
            except ValueError:
                return self.reply(400)
            return self.reply(200, {"summary": SUMMARY, "entries": entries, "nextCursor": None})
        if path == f"{HISTORY}/{ORIGINAL}/versions":
            return self.reply(200, [{"id": ORIGINAL, "action": "original", "authorId": PRINCIPAL,
                                    "amountMinor": "5500", "description": "Padaria V234",
                                    "occurredAt": ORIGINAL_STAMP, "createdAt": ORIGINAL_STAMP}])
        return self.reply(404)

    def do_POST(self):
        path = urlsplit(self.path).path
        if path == "/v1/auth/logout":
            return self.reply(204)
        if path != "/v1/auth/login":
            return self.reply(405)
        size = int(self.headers.get("Content-Length", "0"))
        if not 0 < size <= 4096:
            return self.reply(400)
        try:
            data = json.loads(self.rfile.read(size))
        except ValueError:
            return self.reply(400)
        if not isinstance(data, dict) or data.get("email") != EMAIL:
            return self.reply(401)
        return self.reply(200, {"accessToken": ACCESS, "refreshToken": "synthetic-history",
                                "tokenType": "Bearer", "expiresIn": 900})


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port_file", type=Path)
    args = parser.parse_args()
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        args.port_file.write_text(str(server.server_port))
        server.serve_forever()
