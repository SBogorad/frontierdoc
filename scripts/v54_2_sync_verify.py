#!/usr/bin/env python3
"""V54.1-01: oфлайн-очередь и автосинхронизация при появлении сети.

Проверяет: постановка операции в очередь, автоматическая отправка, bearer-token,
идемпотентность, журнал попыток и сохранение операции при отказе сервера.
"""
from __future__ import annotations
import os

import json
from pathlib import Path

from playwright.sync_api import sync_playwright

BASE = "http://localhost:4000"
CHROME = os.environ.get("FRONTIER_CHROME") or os.path.expanduser(
    "~/.cache/ms-playwright/chromium-1234/chrome-linux64/chrome"
)
REMOTE = "http://localhost:59999/remote"
OUT = Path(__file__).resolve().parents[1] / "reports" / "v54_2_sync_e2e.json"


def main() -> int:
    report: dict = {"passed": False, "checks": {}, "errors": []}
    received: list[dict] = []
    mode = {"status": 201}

    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, executable_path=CHROME, args=["--no-sandbox"])
        context = browser.new_context(viewport={"width": 1280, "height": 900})
        context.add_init_script(
            "window.localStorage.setItem('frontierdoc_sync_url', '" + REMOTE + "');"
            "window.localStorage.setItem('frontierdoc_sync_token', 'aegis-test-token');"
        )
        page = context.new_page()

        def capture(route):
            request = route.request
            received.append({
                "method": request.method,
                "body": json.loads(request.post_data or "{}"),
                "idempotency_key": request.headers.get("x-idempotency-key"),
                "authorization": request.headers.get("authorization"),
            })
            route.fulfill(status=mode["status"], content_type="application/json", body="{}")

        context.route(REMOTE + "/api/dispatch", capture)
        page.goto(BASE + "/app?mode=local&nosse=1", wait_until="domcontentloaded")
        page.wait_for_function("window.__FRONTIER_OFFLINE__ === true", timeout=20000)

        page.evaluate(
            """() => fetch('/api/dispatch', {
                method: 'POST', headers: {'Content-Type':'application/json'},
                body: JSON.stringify({title:'Синхронный приказ V54.2', amount_sesterces:100000,
                                      body_text:'Доставить 1000 кряжей', home_unit:'ROME-HQ'})
            }).then(r => r.json())"""
        )
        deadline = 10000
        while len(received) == 0 and deadline > 0:
            page.wait_for_timeout(200)
            deadline -= 200
        status = page.evaluate("async () => await (await fetch('/api/sync/status')).json()")
        report["checks"]["delivered"] = len(received) == 1
        report["checks"]["idempotency_key"] = bool(received and received[0]["idempotency_key"])
        report["checks"]["bearer_token"] = bool(received and received[0]["authorization"] == "Bearer aegis-test-token")
        report["checks"]["queue_empty_after_success"] = status["pending_count"] == 0
        report["checks"]["journal_has_synced"] = any(x["status"] == "synced" for x in status["journal"])
        report["checks"]["body_saved"] = bool(received and received[0]["body"].get("body_text") == "Доставить 1000 кряжей")

        # failure branch
        mode["status"] = 500
        page.evaluate(
            """() => fetch('/api/dispatch', {
                method: 'POST', headers: {'Content-Type':'application/json'},
                body: JSON.stringify({title:'Отложенный приказ', amount_sesterces:120000, body_text:'Резерв'})
            }).then(r => r.json())"""
        )
        report_obj = page.evaluate("async () => await (await fetch('/api/sync/flush', {method:'POST'})).json()")
        failed_status = page.evaluate("async () => await (await fetch('/api/sync/status')).json()")
        report["checks"]["failure_counted"] = report_obj["failed"] >= 1
        report["checks"]["pending_kept"] = failed_status["pending_count"] == 1
        report["checks"]["error_recorded"] = any(
            x["status"] == "pending" and x.get("last_error") for x in failed_status["journal"]
        )

        # retry on online event
        mode["status"] = 201
        page.evaluate("window.dispatchEvent(new Event('online'))")
        deadline = 10000
        while True:
            s = page.evaluate("async () => await (await fetch('/api/sync/status')).json()")
            if s["pending_count"] == 0 or deadline <= 0:
                break
            page.wait_for_timeout(200)
            deadline -= 200
        final_status = page.evaluate("async () => await (await fetch('/api/sync/status')).json()")
        report["checks"]["retry_on_online"] = final_status["pending_count"] == 0
        report["checks"]["two_unique_ops"] = len({r["idempotency_key"] for r in received}) >= 2
        report["received_count"] = len(received)
        browser.close()

    report["passed"] = all(report["checks"].values())
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False))
    return 0 if report["passed"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
