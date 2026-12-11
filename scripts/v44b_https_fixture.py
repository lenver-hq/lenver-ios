#!/usr/bin/env python3
"""Loopback-only, in-memory HTTPS fixture for the two V4.4B accessibility audits."""

from __future__ import annotations

import argparse
import copy
import json
import re
import secrets
import ssl
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit


DEFAULT_PORT = 55456
SYNTHETIC_EMAIL = "i4-a@example.test"
PRINCIPAL_ID = "a4400000-0000-4000-8000-000000000001"
ACCOUNT_ID = "a4400000-0000-4000-8000-000000000002"
PADARIA_ID = "a4400000-0000-4000-8000-000000000003"
STAMP = "2026-11-18T12:00:00Z"


SUMMARY = {
    "principalId": PRINCIPAL_ID,
    "account": {
        "id": ACCOUNT_ID,
        "name": "Conta principal",
        "currency": "BRL",
        "createdAt": "2026-11-14T12:00:00Z",
    },
    "legacyAccounts": [],
    "status": "available",
    "base": {
        "baseMinor": "90000",
        "coverageStart": "2026-11-14T12:00:00Z",
        "referenceZone": "America/Sao_Paulo",
        "confirmedAt": "2026-11-14T12:00:00Z",
    },
    "balanceMinor": "78200",
    "baseSuspended": False,
    "revision": "6",
    "legacyAdoptionAvailable": False,
    "asOf": STAMP,
}


def movement(identifier: str, amount: str, description: str, occurred_at: str) -> dict:
    return {
        "id": identifier,
        "accountId": ACCOUNT_ID,
        "type": "expense",
        "amountMinor": amount,
        "currency": "BRL",
        "description": description,
        "occurredAt": occurred_at,
        "occurrenceDay": None,
        "occurrenceZone": None,
        "auditAction": None,
        "coverage": "covered",
        "createdAt": STAMP,
    }


MOVEMENTS = [
    movement("a4400000-0000-4000-8000-000000000004", "1800", "Café depois do corte", "2026-11-18T12:10:00Z"),
    movement("a4400000-0000-4000-8000-000000000005", "5500", "Despesa anterior", "2026-11-18T10:00:00Z"),
    movement("a4400000-0000-4000-8000-000000000006", "2000", "Despesa duplicada I4", "2026-11-16T15:00:00Z"),
    movement(PADARIA_ID, "2500", "Padaria I4", "2026-11-15T15:00:00Z"),
]


PADARIA_VERSIONS = [
    {
        "id": PADARIA_ID,
        "action": "original",
        "authorId": PRINCIPAL_ID,
        "reason": None,
        "amountMinor": "2500",
        "description": "Padaria I4",
        "occurrenceDay": None,
        "occurredAt": "2026-11-15T15:00:00Z",
        "createdAt": STAMP,
        "revision": "5",
    }
]


COUNTERS = {
    "loginCount": 0,
    "logoutCount": 0,
    "sessionReadCount": 0,
    "accountReadCount": 0,
    "pendingIntentsReadCount": 0,
    "historyReadCount": 0,
    "movementVersionsReadCount": 0,
    "unauthorizedReadCount": 0,
    "rejectedFinancialWriteCount": 0,
    "requestCounts": {},
}
LOCK = threading.Lock()
ACTIVE_TOKENS: dict[str, str] = {}
ACTIVE_REFRESH_TOKENS: dict[str, str] = {}
ROUTE_HISTORY: list[tuple[str, str, int]] = []
ACCOUNT_ID_PATTERN = re.compile(r"^/mvp/account/([0-9a-f-]+)/history$", re.IGNORECASE)
VERSION_PATH_PATTERN = re.compile(
    r"^/mvp/account/([0-9a-f-]+)/history/([0-9a-f-]+)/versions$",
    re.IGNORECASE,
)


def validate_fixture_contract() -> None:
    expense_total = sum(int(entry["amountMinor"]) for entry in MOVEMENTS)
    if int(SUMMARY["base"]["baseMinor"]) - expense_total != int(SUMMARY["balanceMinor"]):
        raise ValueError("The in-memory account balance does not match its synthetic movements")
    if SUMMARY["account"]["id"] != ACCOUNT_ID or not any(
        entry["id"] == PADARIA_ID and entry["description"] == "Padaria I4"
        for entry in MOVEMENTS
    ):
        raise ValueError("The fixture is missing the Padaria I4 account history state")
    if not PADARIA_VERSIONS or PADARIA_VERSIONS[0]["action"] != "original":
        raise ValueError("The fixture is missing the original Padaria I4 movement version")


def fixture_state() -> dict:
    with LOCK:
        return {
            "mode": "local_https_v44b_accessibility",
            "boundAddress": "127.0.0.1",
            "persistentStore": False,
            "externalCalls": 0,
            "financialWritesAccepted": 0,
            **copy.deepcopy(COUNTERS),
            "accountSummary": copy.deepcopy(SUMMARY),
            "movements": copy.deepcopy(MOVEMENTS),
            "movementVersions": copy.deepcopy(PADARIA_VERSIONS),
        }


class LocalOnlyHTTPServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = False


class FixtureHandler(BaseHTTPRequestHandler):
    server_version = "Lenver-V44B-Fixture"
    sys_version = ""

    def log_message(self, *_args) -> None:
        return

    def _record(self, status: int, *, count: bool = True) -> None:
        path = urlsplit(self.path).path
        if count:
            key = f"{self.command} {path}"
            with LOCK:
                COUNTERS["requestCounts"][key] = COUNTERS["requestCounts"].get(key, 0) + 1
                ROUTE_HISTORY.append((self.command, path, status))
        print(f"{self.command} {path} {status}", flush=True)

    def _reply(self, status: int, payload=None, *, count: bool = True, headers=None) -> None:
        self._record(status, count=count)
        body = b"" if payload is None else json.dumps(payload, separators=(",", ":")).encode()
        self.send_response(status)
        if payload is not None:
            self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(len(body)))
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _authorized(self) -> bool:
        value = self.headers.get("Authorization", "")
        token = value.removeprefix("Bearer ") if value.startswith("Bearer ") else ""
        with LOCK:
            return token in ACTIVE_TOKENS

    def _unauthorized(self) -> None:
        with LOCK:
            COUNTERS["unauthorizedReadCount"] += 1
        self._reply(401, {"statusCode": 401, "message": "Unauthorized"})

    def _read_json(self) -> tuple[dict | None, int | None]:
        try:
            size = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            return None, 400
        if size < 0 or size > 4096:
            self.close_connection = True
            return None, 413
        try:
            raw = self.rfile.read(size) if size else b"{}"
            value = json.loads(raw)
        except (json.JSONDecodeError, UnicodeDecodeError):
            return None, 400
        return (value, None) if isinstance(value, dict) else (None, 400)

    def do_GET(self) -> None:
        path = urlsplit(self.path).path
        normalized_path = path.lower()

        if normalized_path == "/__fixture/state":
            with LOCK:
                key = f"{self.command} {path}"
                COUNTERS["requestCounts"][key] = COUNTERS["requestCounts"].get(key, 0) + 1
                ROUTE_HISTORY.append((self.command, path, 200))
            self._reply(200, fixture_state(), count=False)
            return

        if normalized_path == "/health":
            self._reply(200, {"status": "ok"})
            return

        if normalized_path == "/v1/auth/session":
            if not self._authorized():
                self._unauthorized()
                return
            with LOCK:
                COUNTERS["sessionReadCount"] += 1
            self._reply(200, {
                "email": SYNTHETIC_EMAIL,
                "passwordVerified": True,
                "hasPassword": True,
                "hasApple": False,
                "financialAccess": True,
                "authMethod": "password",
            })
            return

        if not self._authorized():
            self._unauthorized()
            return

        if normalized_path == "/mvp/account":
            with LOCK:
                COUNTERS["accountReadCount"] += 1
            self._reply(200, copy.deepcopy(SUMMARY))
            return

        if normalized_path == f"/mvp/account/{ACCOUNT_ID}".lower():
            with LOCK:
                COUNTERS["accountReadCount"] += 1
            self._reply(200, copy.deepcopy(SUMMARY))
            return

        if normalized_path == "/mvp/intents/pending":
            with LOCK:
                COUNTERS["pendingIntentsReadCount"] += 1
            self._reply(200, {"intents": []})
            return

        history_match = ACCOUNT_ID_PATTERN.fullmatch(path)
        if history_match:
            if history_match.group(1).lower() != ACCOUNT_ID:
                self._reply(404, {"statusCode": 404, "message": "Not Found"})
                return
            with LOCK:
                COUNTERS["historyReadCount"] += 1
            query = parse_qs(urlsplit(self.path).query)
            entries = copy.deepcopy(MOVEMENTS)
            search = query.get("search", [""])[0].strip().casefold()
            movement_type = query.get("type", [""])[0]
            if search:
                entries = [
                    entry for entry in entries
                    if search in (entry.get("description") or "").casefold()
                ]
            if movement_type:
                entries = [entry for entry in entries if entry["type"] == movement_type]
            self._reply(200, {
                "summary": copy.deepcopy(SUMMARY),
                "entries": entries,
                "nextCursor": None,
            })
            return

        version_match = VERSION_PATH_PATTERN.fullmatch(path)
        if version_match:
            account_id, movement_id = (value.lower() for value in version_match.groups())
            if account_id != ACCOUNT_ID or movement_id != PADARIA_ID:
                self._reply(404, {"statusCode": 404, "message": "Not Found"})
                return
            with LOCK:
                COUNTERS["movementVersionsReadCount"] += 1
            self._reply(200, copy.deepcopy(PADARIA_VERSIONS))
            return

        self._reply(404, {"statusCode": 404, "message": "Not Found"})

    def do_POST(self) -> None:
        path = urlsplit(self.path).path
        normalized_path = path.lower()
        body, error = self._read_json()
        if error is not None:
            self._reply(error, {"statusCode": error, "message": "Invalid request"})
            return

        if normalized_path.startswith("/mvp/"):
            with LOCK:
                COUNTERS["rejectedFinancialWriteCount"] += 1
            self.close_connection = True
            self._reply(405, {
                "statusCode": 405,
                "message": "Financial writes are disabled in the V44B read-only fixture",
            }, headers={"Allow": "GET", "Connection": "close"})
            return

        if normalized_path == "/v1/auth/login":
            password = body.get("password")
            if body.get("email") != SYNTHETIC_EMAIL or not isinstance(password, str) or not password:
                self._reply(401, {"statusCode": 401, "message": "Unauthorized"})
                return
            access_token = secrets.token_urlsafe(32)
            refresh_token = secrets.token_urlsafe(32)
            with LOCK:
                COUNTERS["loginCount"] += 1
                ACTIVE_TOKENS[access_token] = SYNTHETIC_EMAIL
                ACTIVE_REFRESH_TOKENS[refresh_token] = access_token
            self._reply(200, {
                "accessToken": access_token,
                "refreshToken": refresh_token,
                "tokenType": "Bearer",
                "expiresIn": 900,
            })
            return

        if normalized_path == "/v1/auth/logout":
            with LOCK:
                refresh_token = body.get("refreshToken")
                access_token = ACTIVE_REFRESH_TOKENS.pop(refresh_token, None) if isinstance(refresh_token, str) else None
                if access_token:
                    ACTIVE_TOKENS.pop(access_token, None)
                if isinstance(refresh_token, str) and refresh_token:
                    COUNTERS["logoutCount"] += 1
            self._reply(204)
            return

        self._reply(405, {"statusCode": 405, "message": "Method Not Allowed"}, headers={"Allow": "GET"})

    def do_PUT(self) -> None:
        self._reject_method()

    def do_PATCH(self) -> None:
        self._reject_method()

    def do_DELETE(self) -> None:
        self._reject_method()

    def _reject_method(self) -> None:
        path = urlsplit(self.path).path
        if path.lower().startswith("/mvp/"):
            with LOCK:
                COUNTERS["rejectedFinancialWriteCount"] += 1
        self.close_connection = True
        self._reply(405, {"statusCode": 405, "message": "Method Not Allowed"}, headers={
            "Allow": "GET",
            "Connection": "close",
        })


def main() -> None:
    validate_fixture_contract()
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tls-dir", required=True, type=Path, help="Directory containing localhost.key and localhost.pem")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT)
    args = parser.parse_args()
    key_path = args.tls_dir / "localhost.key"
    cert_path = args.tls_dir / "localhost.pem"
    if not key_path.is_file() or not cert_path.is_file():
        parser.error("--tls-dir must contain localhost.key and localhost.pem")
    if not 1 <= args.port <= 65535:
        parser.error("--port must be between 1 and 65535")

    server = LocalOnlyHTTPServer(("127.0.0.1", args.port), FixtureHandler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.load_cert_chain(certfile=cert_path, keyfile=key_path)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    print(f"V44B HTTPS fixture ready at https://localhost:{args.port} (bound to 127.0.0.1)", flush=True)
    try:
        server.serve_forever(poll_interval=0.25)
    except KeyboardInterrupt:
        print("V44B HTTPS fixture stopping", flush=True)
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
