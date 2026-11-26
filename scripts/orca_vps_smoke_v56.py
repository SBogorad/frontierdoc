#!/usr/bin/env python3
"""Live VPS smoke & security suite for Orca (v55.2.1 & v56.0.0).
Zero external dependencies (Python 3 stdlib only).

Usage on VPS:
  # Stage 1 (right now on release/v55.2.1):
  python3 scripts/orca_vps_smoke_v56.py --base-url http://127.0.0.1:4000 --stage v55 --token "$API_TOKEN"

  # Stage 2 (after v56.0.0 with PotentialGuardRouter is deployed):
  python3 scripts/orca_vps_smoke_v56.py --base-url http://127.0.0.1:4000 --stage v56 --token "$API_TOKEN"

  # Local self-test without a running VPS:
  python3 scripts/orca_vps_smoke_v56.py --self-test
"""
import argparse
import http.server
import json
import socketserver
import sys
import threading
import urllib.error
import urllib.request

FORBIDDEN_LEAK_KEYS = ("health_status", "salary_rub", "family_status", "passport", "phone")


def req(base_url, method, path, payload=None, token=None, timeout=10):
    url = base_url.rstrip("/") + path
    headers = {"Accept": "application/json"}
    data = None
    if payload is not None:
        data = json.dumps(payload).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(request, timeout=timeout) as resp:
            return resp.status, resp.read().decode("utf-8", errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode("utf-8", errors="replace")


def check(name, cond, detail=""):
    if not cond:
        print(f"FAIL: {name} {detail}")
        sys.exit(1)
    print(f"PASS: {name}")


def run_suite(base_url, stage, token):
    # 1. /healthz
    st, body = req(base_url, "GET", "/healthz")
    check("1. GET /healthz == 200", st == 200, f"got {st}")

    # 2. /app UI reachable
    st, body = req(base_url, "GET", "/app")
    check("2. GET /app == 200", st == 200 and len(body) > 50, f"got {st}")

    # 3. Fail-closed auth check (no token -> must be 401, never 200)
    probe_path = "/api/v1/potential/evaluate" if stage == "v56" else "/api/documents"
    st, body = req(base_url, "POST", probe_path, payload={"probe": True}, token=None)
    check(f"3. Unauthenticated POST {probe_path} rejected (401)", st == 401, f"got {st}: {body[:120]}")

    if stage == "v55":
        print("ORCA_VPS_SMOKE_V55_OK 3/3")
        return

    if not token:
        print("FAIL: --token is required for --stage v56")
        sys.exit(2)

    # 4. v56: focus window protection + zero leak of sensitive fields
    st, body = req(
        base_url,
        "POST",
        "/api/v1/potential/evaluate",
        payload={
            "profile": {
                "employee_id": "vps-emp-1",
                "daily_capacity_min": 480,
                "assigned_min": 120,
                "focus_window_active": True,
                "health_status": "confidential_health",
                "salary_rub": 195000,
                "phone": "+79001112233",
            },
            "task": {"id": "r1", "category": "routine", "duration_min": 20, "urgent": False},
        },
        token=token,
    )
    check("4. POST /api/v1/potential/evaluate == 200", st == 200, f"got {st}: {body[:120]}")
    data = json.loads(body)
    check("5. Focus window protects against routine", data.get("decision") == "deny" and data.get("code") == "focus_window_protected", str(data))
    check("6. Zero sensitive fields leaked in response", all(k not in body for k in FORBIDDEN_LEAK_KEYS), body[:120])

    # 5. v56: overload cap (>85%)
    st, body = req(
        base_url,
        "POST",
        "/api/v1/potential/evaluate",
        payload={
            "profile": {"employee_id": "vps-star", "daily_capacity_min": 480, "assigned_min": 395},
            "task": {"id": "c-heavy", "category": "core", "duration_min": 30},
        },
        token=token,
    )
    data = json.loads(body)
    check("7. 85% overload cap enforced", st == 200 and data.get("code") == "overload_cap_exceeded", f"{st} {data}")

    # 6. v56: recommend top tasks + offload routine
    st, body = req(
        base_url,
        "POST",
        "/api/v1/potential/recommend",
        payload={
            "profile": {"employee_id": "vps-emp-2", "skills": ["routing"], "daily_capacity_min": 480, "assigned_min": 60},
            "tasks": [
                {"id": "r1", "category": "routine", "duration_min": 35},
                {"id": "c1", "category": "core", "duration_min": 90, "impact": 3, "required_skills": ["routing"]},
            ],
        },
        token=token,
    )
    data = json.loads(body)
    check("8. POST /api/v1/potential/recommend returns focus_tasks + saved_routine_min", st == 200 and data.get("saved_routine_min") == 35 and len(data.get("focus_tasks", [])) == 1, f"{st} {data}")

    # 7. v56: fairness check
    st, body = req(
        base_url,
        "POST",
        "/api/v1/potential/fairness",
        payload={
            "profiles": [
                {"employee_id": "a", "daily_capacity_min": 480, "assigned_min": 240},
                {"employee_id": "b", "daily_capacity_min": 480, "assigned_min": 240},
                {"employee_id": "star", "daily_capacity_min": 480, "assigned_min": 432},
            ]
        },
        token=token,
    )
    data = json.loads(body)
    check("9. POST /api/v1/potential/fairness flags overloaded star", st == 200 and data.get("status") == "rebalance_required" and "star" in data.get("overloaded_ids", []), f"{st} {data}")

    print("ORCA_VPS_SMOKE_V56_OK 9/9")


def run_self_test():
    class MockHandler(http.server.BaseHTTPRequestHandler):
        def log_message(self, fmt, *args):
            pass

        def _send(self, code, payload, ctype="application/json"):
            raw = payload.encode("utf-8") if isinstance(payload, str) else json.dumps(payload).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", ctype)
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self):
            if self.path == "/healthz":
                return self._send(200, {"status": "ok"})
            if self.path == "/app":
                return self._send(200, "<html><body><h1>FrontierDoc v56.0.0</h1></body></html>", "text/html")
            return self._send(404, {"error": "not_found"})

        def do_POST(self):
            if self.headers.get("Authorization") != "Bearer test-secret-token":
                return self._send(401, {"error": "unauthorized"})
            length = int(self.headers.get("Content-Length", "0"))
            body = json.loads(self.rfile.read(length).decode("utf-8"))
            if self.path == "/api/v1/potential/evaluate":
                p = body.get("profile", {})
                t = body.get("task", {})
                if t.get("category") == "routine" and p.get("focus_window_active") and not t.get("urgent"):
                    return self._send(200, {"decision": "deny", "code": "focus_window_protected"})
                if p.get("assigned_min", 0) + t.get("duration_min", 0) > int(p.get("daily_capacity_min", 480) * 0.85):
                    return self._send(200, {"decision": "deny", "code": "overload_cap_exceeded"})
                return self._send(200, {"decision": "allow"})
            if self.path == "/api/v1/potential/recommend":
                return self._send(200, {"focus_tasks": [{"id": "c1"}], "saved_routine_min": 35})
            if self.path == "/api/v1/potential/fairness":
                return self._send(200, {"status": "rebalance_required", "overloaded_ids": ["star"]})
            return self._send(404, {"error": "not_found"})

    with socketserver.TCPServer(("127.0.0.1", 0), MockHandler) as srv:
        port = srv.server_address[1]
        t = threading.Thread(target=srv.serve_forever, daemon=True)
        t.start()
        try:
            run_suite(f"http://127.0.0.1:{port}", "v56", "test-secret-token")
        finally:
            srv.shutdown()


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--base-url", default="http://127.0.0.1:4000")
    ap.add_argument("--stage", choices=["v55", "v56"], default="v56")
    ap.add_argument("--token", default="")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()
    if args.self_test:
        run_self_test()
    else:
        run_suite(args.base_url, args.stage, args.token)
