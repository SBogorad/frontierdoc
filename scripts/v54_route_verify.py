#!/usr/bin/env python3
"""V54-05/V54-06: browser regression of the six historical routes and offline isolation."""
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
EXAMPLES = Path(__file__).resolve().parents[1] / "docs" / "route_examples"
NAMES = ["basic-fixed", "parallel-queue", "batch-workload", "priority-queue", "fifo-vs-priority", "sla-calendar"]
OUT = Path(__file__).resolve().parents[1] / "reports" / "v54_route_e2e.json"
ACTION = "Проверить и смоделировать маршрут"


def external(url: str) -> bool:
    parsed = urlparse(url)
    if parsed.scheme in ("data", "blob", "about", ""):
        return False
    return parsed.hostname not in ("localhost", "127.0.0.1")


def main() -> int:
    report: dict = {"routes": [], "offline": {}, "errors": []}
    with sync_playwright() as p:
        browser = p.chromium.launch(headless=True, executable_path=CHROME, args=["--no-sandbox"])
        context = browser.new_context(viewport={"width": 1280, "height": 900})
        page = context.new_page()
        console_errors: list[str] = []
        page.on("console", lambda msg: console_errors.append(msg.text) if msg.type == "error" else None)

        for name in NAMES:
            model = json.dumps(json.loads((EXAMPLES / (name + ".json")).read_text(encoding="utf-8"))["model"], ensure_ascii=False)
            page.goto(BASE + "/app?screen=routes&nosse=1", wait_until="domcontentloaded")
            page.locator("textarea.route-model").wait_for(timeout=20000)
            page.locator("textarea.route-model").fill(model)
            page.get_by_role("button", name=ACTION).click()
            page.get_by_text("Прогноз маршрута").wait_for(timeout=30000)
            text = page.locator(".routes-screen").inner_text()
            validation_ok = "Структура маршрута корректна." in text
            cost_ok = "Средняя стоимость" in text and "₽" in text and "€" not in text
            report["routes"].append({"name": name, "validation_ok": validation_ok, "cost_ok": cost_ok})
            if not validation_ok or not cost_ok:
                report["errors"].append(name + ": " + text[:500])

        page.goto(BASE + "/app?screen=routes&nosse=1", wait_until="domcontentloaded")
        page.wait_for_function("navigator.serviceWorker && navigator.serviceWorker.controller", timeout=20000)
        caches = page.evaluate("async () => await caches.keys()")
        cached = page.evaluate("async () => { const keys = await caches.keys(); const out = {}; for (const k of keys) { const c = await caches.open(k); out[k] = (await c.keys()).map(r => new URL(r.url).pathname); } return out; }")
        core_cached = [k for k, paths in cached.items() if any("/board-core/" in p for p in paths)]
        requests: list[str] = []
        page.on("request", lambda req: requests.append(req.url))

        context.set_offline(True)
        page.reload(wait_until="domcontentloaded", timeout=30000)
        page.locator("textarea.route-model").wait_for(timeout=20000)
        page.get_by_role("button", name=ACTION).click()
        page.get_by_text("Прогноз маршрута").wait_for(timeout=30000)
        offline_text = page.locator(".routes-screen").inner_text()
        ext = sorted({u for u in requests if external(u)})
        report["offline"] = {
            "cache_keys": caches,
            "core_cache": core_cached,
            "requests": requests,
            "external_requests": ext,
            "simulation_ok": "Прогноз маршрута" in offline_text and "₽" in offline_text,
            "body_ok": "body_text" not in offline_text,
        }
        if ext:
            report["errors"].append("external requests: " + ", ".join(ext[:5]))
        if not core_cached:
            report["errors"].append("board-core assets are not in the service worker cache")
        if console_errors:
            report["errors"].append("console: " + "; ".join(console_errors[:5]))
        context.set_offline(False)
        browser.close()

    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(report, ensure_ascii=False, indent=2), encoding="utf-8")
    print(json.dumps({"passed": not report["errors"], "routes": len(report["routes"]), "errors": report["errors"]}, ensure_ascii=False))
    return 0 if not report["errors"] else 1


if __name__ == "__main__":
    sys.exit(main())
