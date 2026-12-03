#!/usr/bin/env python3
"""v55.0.0 product smoke: visual routes studio + zero-meeting preflight in browser."""
from __future__ import annotations
import os

import json
import sys
from pathlib import Path
from urllib.parse import urlparse

from playwright.sync_api import sync_playwright

BASE = "http://localhost:4000"
CHROME = os.environ.get("FRONTIER_CHROME") or os.path.expanduser(
    "~/.cache/ms-playwright/chromium-1234/chrome-linux64/chrome"
)
OUT = Path(__file__).resolve().parents[1] / "reports" / "v55_product_ui.json"


def external(url: str) -> bool:
    parsed = urlparse(url)
    if parsed.scheme in ("data", "blob", "about", ""):
        return False
    return parsed.hostname not in ("localhost", "127.0.0.1")


def main() -> int:
    report: dict = {"routes": {}, "meetings": {}, "errors": []}
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, executable_path=CHROME, args=["--no-sandbox"])
        context = browser.new_context(viewport={"width": 1280, "height": 900})
        page = context.new_page()
        console_errors: list[str] = []
        requests: list[str] = []
        page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)
        page.on("request", lambda req: requests.append(req.url))

        page.goto(BASE + "/app?screen=routes&nosse=1", wait_until="domcontentloaded")
        page.locator(".route-studio").wait_for(timeout=20000)
        count = page.locator(".studio-route").count()
        if count != 6:
            report["errors"].append("routes: expected 6 historical routes, got " + str(count))
        before = page.locator(".studio-summary").inner_text()
        if "₽" not in before:
            report["errors"].append("routes: no ruble estimate in summary")
        page.locator(".studio-route").nth(1).click()
        page.locator(".studio-node").nth(1).click()
        page.locator('[data-edit="duration"][data-delta="1"]').click()
        after = page.locator(".studio-summary").inner_text()
        report["routes"] = {
            "historical_routes": count,
            "svg_nodes": page.locator(".studio-node").count(),
            "summary_before": before,
            "summary_after": after,
            "recalculated": before != after,
        }
        if before == after:
            report["errors"].append("routes: one-click edit did not recalculate estimate")

        page.locator("#fd-ri-fab").wait_for(timeout=10000)
        page.locator("#fd-ri-fab").click()
        page.locator("#fd-ri-drawer.open").wait_for(timeout=10000)
        inspector_tabs = page.locator(".fd-ri-tab").count()
        report["inspector"] = {
            "visible": True,
            "tabs": inspector_tabs,
            "title": page.locator(".fd-ri-title").inner_text(),
        }
        if inspector_tabs != 3:
            report["errors"].append("inspector: expected 3 tabs, got " + str(inspector_tabs))
        page.locator("#fd-ri-close-btn").click()

        page.goto(BASE + "/app?screen=meetings&nosse=1", wait_until="domcontentloaded")
        page.get_by_role("button", name="Проверить до совещания").click()
        page.locator(".meeting-preflight").wait_for(timeout=20000)
        preflight = page.locator(".meeting-preflight").inner_text()
        report["meetings"] = {"preflight": preflight, "has_cost": "₽" in preflight}
        if "₽" not in preflight:
            report["errors"].append("meetings: no ruble cost in preflight")
        if ("Совещание не нужно" not in preflight) and ("Нужен созвон" not in preflight):
            report["errors"].append("meetings: no zero-meeting decision")

        ext = sorted({u for u in requests if external(u)})
        report["external_requests"] = ext
        if ext:
            report["errors"].append("external requests: " + ", ".join(ext[:5]))
        if console_errors:
            report["errors"].append("console: " + "; ".join(console_errors[:5]))
        page.goto(BASE + "/app?screen=routes&nosse=1", wait_until="domcontentloaded")
        page.wait_for_function("navigator.serviceWorker && navigator.serviceWorker.controller", timeout=20000)
        page.evaluate("async () => await caches.keys()")
        context.set_offline(True)
        page.reload(wait_until="domcontentloaded", timeout=30000)
        page.locator(".route-studio").wait_for(timeout=20000)
        offline_summary = page.locator(".studio-summary").inner_text()
        report["offline"] = {"summary": offline_summary, "ok": "₽" in offline_summary}
        if "₽" not in offline_summary:
            report["errors"].append("offline studio lost estimate")
        context.set_offline(False)
        browser.close()

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"passed": not report["errors"], "routes": report["routes"], "meetings_has_cost": report["meetings"].get("has_cost"), "errors": report["errors"]}, ensure_ascii=False))
    return 0 if not report["errors"] else 1


if __name__ == "__main__":
    sys.exit(main())
