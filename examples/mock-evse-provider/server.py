#!/usr/bin/env python3
"""Minimal vendor-neutral EVSE provider implementing Domikia Provider Protocol v1."""

import argparse
import hmac
import json
import os
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class MockEVSEState:
    def __init__(self):
        self.lock = threading.Lock()
        self.plugged = True
        self.charging = False
        self.mode = "valley_schedule"
        self.target_soc = 90
        self.guest_allow = False
        self.guest_limit_kwh = 10.0
        self.session_kwh = 0.0
        self.month_kwh = 42.6
        self.total_kwh = 1280.4
        self.plug_cycle_id = "evse-cyc-001"
        self.seen_keys = {}

    def snapshot(self):
        with self.lock:
            power_kw = 6.95 if self.charging else 0.0
            voltage = 228.5 if self.charging else 230.0
            current = 30.4 if self.charging else 0.0
            state = {
                "connected": True,
                "cloud_online": True,
                "status_code": 104 if self.charging else (102 if self.plugged else 101),
                "status_desc": "Charging" if self.charging else ("Plugged Standby" if self.plugged else "Idle"),
                "plugged": self.plugged,
                "charging": self.charging,
                "vehicle": "self",
                "vehicle_label": "Primary Vehicle",
                "mode": self.mode,
                "target_soc": self.target_soc,
                "plug_cycle_id": self.plug_cycle_id,
                "power_kw": power_kw,
                "voltage": voltage,
                "current": current,
                "session_kwh": self.session_kwh,
                "efficiency_pct": 92.4,
                "month_charger_kwh": self.month_kwh,
                "total_charger_kwh": self.total_kwh,
                "guest_allow": self.guest_allow,
                "guest_alert": False,
                "guest_limit_kwh": self.guest_limit_kwh,
                "token_refresh_days": 30.0,
                "current_month": time.strftime("%Y.%m"),
            }
            now_ts = int(time.time())
            return {
                "connected": True,
                "observedAt": now_ts,
                "measuredAt": now_ts,
                "cycleId": self.plug_cycle_id,
                "data": state,
            }

    def execute(self, action, body):
        if not isinstance(body, dict):
            return 400, {"ok": False, "uncertain": False, "error": "body must be a JSON object"}
        idem_key = str(body.get("idempotencyKey") or "").strip()
        if len(idem_key) < 8 or len(idem_key) > 128:
            return 400, {"ok": False, "uncertain": False, "error": "invalid or missing idempotencyKey"}
        params = body.get("params") if isinstance(body.get("params"), dict) else {}
        expected_cycle = str(body.get("expectedCycleId") or "").strip()
        with self.lock:
            if idem_key in self.seen_keys:
                prev_key, prev_res = self.seen_keys[idem_key]
                if prev_key != (action, json.dumps(params, sort_keys=True), expected_cycle):
                    return 409, {"ok": False, "uncertain": False, "error": "idempotencyKey payload mismatch"}
                return prev_res
            res = self._apply(action, params, expected_cycle)
            if len(self.seen_keys) > 256:
                self.seen_keys.clear()
            self.seen_keys[idem_key] = ((action, json.dumps(params, sort_keys=True), expected_cycle), res)
            return res

    def _apply(self, action, params, expected_cycle=""):
        if action in ("start", "stop", "guest_allow", "guest_deny") and not expected_cycle:
            return 412, {"ok": False, "uncertain": False, "error": "missing expectedCycleId"}
        if action in ("start", "guest_allow") and not self.plugged:
            return 412, {"ok": False, "uncertain": False, "error": "invalid_charger_state"}
        if action in ("start", "stop", "guest_allow", "guest_deny", "set_guest_limit") and expected_cycle and expected_cycle != self.plug_cycle_id:
            return 412, {"ok": False, "uncertain": False, "error": "plug_cycle_changed"}
        if action == "start":
            if self.charging:
                return 412, {"ok": False, "uncertain": False, "error": "invalid_charger_state"}
            self.charging = True
            return 200, {"ok": True, "uncertain": False, "message": "Charging started"}
        if action == "stop":
            if not self.plugged or not self.charging:
                return 412, {"ok": False, "uncertain": False, "error": "invalid_charger_state"}
            self.charging = False
            return 200, {"ok": True, "uncertain": False, "message": "Charging stopped"}
        if action == "set_mode":
            self.mode = str(params.get("mode") or self.mode)
            return 200, {"ok": True, "uncertain": False, "message": f"Mode set to {self.mode}"}
        if action == "set_target_soc":
            try:
                soc_val = int(params.get("soc", self.target_soc))
            except (TypeError, ValueError):
                return 400, {"ok": False, "uncertain": False, "error": "invalid soc value"}
            self.target_soc = max(50, min(100, soc_val))
            return 200, {"ok": True, "uncertain": False, "message": f"Target SOC set to {self.target_soc}%"}
        if action == "guest_allow":
            if "kwh" in params:
                try:
                    kwh_val = float(params["kwh"])
                except (TypeError, ValueError):
                    return 400, {"ok": False, "uncertain": False, "error": "invalid kwh value"}
                if kwh_val < 0 or kwh_val > 100:
                    return 400, {"ok": False, "uncertain": False, "error": "kwh out of range"}
                self.guest_limit_kwh = round(kwh_val, 1)
            self.guest_allow = True
            return 200, {"ok": True, "uncertain": False, "message": "Guest access updated"}
        if action == "set_guest_limit":
            try:
                kwh_val = float(params["kwh"])
            except (KeyError, TypeError, ValueError):
                return 400, {"ok": False, "uncertain": False, "error": "invalid kwh value"}
            if kwh_val < 0 or kwh_val > 100:
                return 400, {"ok": False, "uncertain": False, "error": "kwh out of range"}
            self.guest_limit_kwh = round(kwh_val, 1)
            return 200, {"ok": True, "uncertain": False, "message": f"Guest limit set to {self.guest_limit_kwh} kWh"}
        if action == "guest_deny":
            self.guest_allow = False
            return 200, {"ok": True, "uncertain": False, "message": "Guest access denied"}
        if action == "refresh":
            return 200, {"ok": True, "uncertain": False, "message": "State refreshed"}
        return 400, {"ok": False, "uncertain": False, "error": f"Unknown action: {action}"}


MANIFEST = {
    "schemaVersion": 1,
    "id": "mock-evse-provider",
    "name": "Mock EVSE Provider",
    "version": "1.0.0",
    "kind": "energy.evse",
    "description": "Reference Domikia Provider Protocol v1 adapter for standard EVSE / OCPP bridges.",
    "pollIntervalSec": 5,
    "capabilities": [
        {"actionId": "start", "label": "Start Charging", "level": "L2", "confirm": "slide", "requiresPrecondition": True},
        {"actionId": "stop", "label": "Stop Charging", "level": "L2", "confirm": "slide", "requiresPrecondition": True},
        {"actionId": "set_mode", "label": "Set Charge Mode", "level": "L1", "confirm": "none", "requiresPrecondition": False},
        {"actionId": "set_target_soc", "label": "Set Target SOC", "level": "L1", "confirm": "none", "requiresPrecondition": False},
        {"actionId": "guest_allow", "label": "Allow Guest", "level": "L3", "confirm": "page", "requiresPrecondition": True},
        {"actionId": "guest_deny", "label": "Deny Guest", "level": "L2", "confirm": "slide", "requiresPrecondition": True},
        {"actionId": "set_guest_limit", "label": "Set Guest Limit", "level": "L3", "confirm": "page", "requiresPrecondition": True},
        {"actionId": "refresh", "label": "Refresh State", "level": "L1", "confirm": "none", "requiresPrecondition": False},
    ],
}


def serve(host, port, token, state):
    class Handler(BaseHTTPRequestHandler):
        def _send(self, code, payload):
            raw = json.dumps(payload, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def _authed(self):
            hdr = (self.headers.get("Authorization") or "").strip()
            return hdr.lower().startswith("bearer ") and hmac.compare_digest(
                hdr[7:].strip().encode("utf-8"),
                token.encode("utf-8"),
            )

        def do_GET(self):
            if self.path == "/v1/healthz":
                return self._send(200, {"ok": True})
            if not self._authed():
                return self._send(401, {"ok": False, "error": "unauthorized"})
            if self.path == "/v1/manifest":
                return self._send(200, MANIFEST)
            if self.path == "/v1/state":
                return self._send(200, state.snapshot())
            return self._send(404, {"ok": False, "error": "not found"})

        def do_POST(self):
            if not self._authed():
                return self._send(401, {"ok": False, "error": "unauthorized"})
            if not self.path.startswith("/v1/actions/"):
                return self._send(404, {"ok": False, "error": "not found"})
            action = self.path[len("/v1/actions/"):].strip("/")
            try:
                raw_len = int(self.headers.get("Content-Length") or 0)
            except ValueError:
                return self._send(400, {"ok": False, "uncertain": False, "error": "invalid content-length"})
            length = min(32768, max(0, raw_len))
            raw = self.rfile.read(length) if length > 0 else b"{}"
            try:
                body = json.loads(raw.decode("utf-8") or "{}")
            except (ValueError, UnicodeDecodeError):
                return self._send(400, {"ok": False, "uncertain": False, "error": "invalid json"})
            code, resp = state.execute(action, body)
            return self._send(code, resp)

        def log_message(self, fmt, *args):
            return

    ThreadingHTTPServer((host, port), Handler).serve_forever()


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Mock Domikia EVSE Provider")
    ap.add_argument("--host", default=os.environ.get("PROVIDER_HOST", "127.0.0.1"))
    ap.add_argument("--port", type=int, default=int(os.environ.get("PROVIDER_PORT", "8092")))
    ap.add_argument("--token", default=os.environ.get("PROVIDER_TOKEN", ""))
    args = ap.parse_args()
    token = args.token.strip()
    if len(token) < 8:
        raise SystemExit("Error: pass --token or set PROVIDER_TOKEN (minimum 8 characters).")
    print(f"Mock EVSE Provider listening on http://{args.host}:{args.port}")
    serve(args.host, args.port, token, MockEVSEState())
