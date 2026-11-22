#!/usr/bin/env python3
"""E2E без сервера: Zero-Server Lustre UI в автономном режиме.

Раздаёт только статику priv/ui/ (как WebViewAssetLoader в APK), открывает
/app?mode=local&nosse=1 и проверяет: 5 демо-документов, 32 фронтира в JS,
локальный турникет для ОБОИХ стилей вызова fetch (url, options) и
fetch(new Request(...)) — P0 v53.2.2, IndexedDB-персистентность, SW и бейдж.
"""

import argparse
import mimetypes
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
STATIC = ROOT / "priv" / "ui"


class StaticHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = urlsplit(self.path).path
        if path in ("/app", "/app/"):
            target = STATIC / "app.html"
        elif path == "/app/sw.js":
            target = STATIC / "sw.js"
        elif path.startswith("/app/static/"):
            target = STATIC / path[len("/app/static/") :]
        elif path == "/healthz":
            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"ok")
            return
        else:
            self.send_error(404)
            return
        try:
            resolved = target.resolve()
            if STATIC.resolve() not in resolved.parents:
                self.send_error(404)
                return
            data = resolved.read_bytes()
        except OSError:
            self.send_error(404)
            return
        ctype, _ = mimetypes.guess_type(str(resolved))
        if resolved.suffix == ".js":
            ctype = "text/javascript; charset=utf-8"
        elif resolved.suffix == ".json" or resolved.suffix == ".webmanifest":
            ctype = "application/json; charset=utf-8"
        elif resolved.suffix == ".html":
            ctype = "text/html; charset=utf-8"
        elif resolved.suffix == ".css":
            ctype = "text/css; charset=utf-8"
        self.send_response(200)
        self.send_header("Content-Type", ctype or "application/octet-stream")
        self.send_header("Cache-Control", "no-cache")
        if path == "/app/sw.js":
            self.send_header("Service-Worker-Allowed", "/app")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, fmt, *args):
        pass


def check():
    from playwright.sync_api import sync_playwright

    errors: list[str] = []
    server = ThreadingHTTPServer(("127.0.0.1", 0), StaticHandler)
    port = server.server_address[1]
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    try:
        with sync_playwright() as pw:
            browser = pw.chromium.launch(
                executable_path="/usr/bin/chromium", headless=True, args=["--no-sandbox"]
            )
            context = browser.new_context(viewport={"width": 1280, "height": 900})
            page = context.new_page()
            page.on("console", lambda m: errors.append(m.text) if m.type == "error" else None)
            page.on("pageerror", lambda e: errors.append(str(e)))
            page.goto(
                f"http://127.0.0.1:{port}/app?mode=local&nosse=1",
                wait_until="load",
                timeout=15000,
            )
            page.wait_for_selector(".task-list .task", timeout=15000)

            tasks = page.locator(".task-list .task").count()
            if tasks < 1:
                errors.append(f"очередь документов пуста: {tasks}")

            mode = page.evaluate("window.FRONTIER_MODE")
            if mode != "local":
                errors.append(f"режим не local: {mode}")
            if not page.evaluate("window.__FRONTIER_OFFLINE__ === true"):
                errors.append("нет флага Zero-Server")
            modules = page.evaluate(
                "window.__frontierOfflineRules && window.__frontierOfflineRules.module_count"
            )
            if modules != 32:
                errors.append(f"в JS не 32 фронтира: {modules}")

            probe = page.evaluate(
                """async () => {
              const r = await fetch('/api/state');
              const j = await r.json();
              return {status: r.status, offline: r.headers.get('X-Frontier-Offline'),
                      docs: j.documents.length, roles: Object.keys(j.roles).length};
            }"""
            )
            if probe.get("status") != 200 or probe.get("offline") != "1":
                errors.append(f"локальный /api/state: {probe}")
            if probe.get("docs", 0) < 5 or probe.get("roles", 0) < 1:
                errors.append(f"пустой локальный снимок: {probe}")

            rules = page.evaluate(
                """() => ({
              blocked: window.__frontierOfflineRules.verify({
                title: '[TBD]', body_text: 'черновик', amount_sesterces: 1000}),
              allowed: window.__frontierOfflineRules.verify({
                title: 'Приказ о выделении нитки графика', body_text: 'проверено',
                amount_sesterces: 1000})
            })"""
            )
            if "AI-ANTISLOP-SIGNAL" not in rules["blocked"].get("reason_codes", []):
                errors.append(f"локальный турникет не блокирует слоп: {rules['blocked']}")
            if not rules["allowed"].get("allowed"):
                errors.append(f"локальный турникет блокирует валидный документ: {rules['allowed']}")

            dispatched = page.evaluate(
                """async () => {
              const r = await fetch('/api/dispatch', {method:'POST',
                headers:{'Content-Type':'application/json'},
                body: JSON.stringify({title:'Локальный приказ о нитке графика',
                  home_unit:'local_device', amount_sesterces:1000,
                  body_text:'проверено локально', actor_kind:'human'})});
              return {status: r.status, body: await r.json()};
            }"""
            )
            if dispatched["status"] != 200 or not dispatched["body"].get("allowed"):
                errors.append(f"локальный dispatch отклонён: {dispatched}")

            # v53.2.2 P0: UI шлёт fetch(new Request('/api/dispatch', ...)), options пуст.
            request_dispatch = page.evaluate(
                """async () => {
              const before = (await (await fetch('/api/state')).json()).documents.length;
              const r = await fetch(new Request('/api/dispatch', {
                method: 'POST',
                headers: {'Content-Type': 'application/json'},
                body: JSON.stringify({title:'Локальный приказ через Request',
                  home_unit:'local_device', amount_sesterces:150000,
                  body_text:'проверено через new Request', actor_kind:'human'})}));
              const body = await r.json();
              const docs = (await (await fetch('/api/state')).json()).documents;
              return {status: r.status, body: body, before: before,
                      after: docs.length, first: docs[0] || {}};
            }"""
            )
            if (request_dispatch["status"] != 200
                    or not request_dispatch["body"].get("allowed")
                    or request_dispatch["after"] != request_dispatch["before"] + 1
                    or not request_dispatch["first"].get("title")
                    or request_dispatch["first"].get("amount_sesterces") != 150000
                    or request_dispatch["first"].get("status") == "quarantined"):
                errors.append(f"dispatch через new Request не прошёл: {request_dispatch}")

            page.reload(wait_until="load", timeout=15000)
            page.wait_for_selector(".task-list .task", timeout=15000)
            after = page.evaluate(
                "fetch('/api/state').then(r => r.json()).then(j => j.documents.length)"
            )
            if after < 7:
                errors.append(f"IndexedDB не сохранила документы после перезапуска: {after}")

            if page.locator(".offline-badge").count() == 0:
                errors.append("нет офлайн-бейджа в Zero-Server режиме")

            try:
                page.wait_for_function(
                    "navigator.serviceWorker && navigator.serviceWorker.controller !== null",
                    timeout=8000,
                )
            except Exception:
                errors.append("Service Worker не активировался без сервера")

            # AC-53.2.2-02: встроенная самопроверка UI — 5 шагов, 0 ошибок.
            selftest = page.evaluate(
                """async () => {
              const btn = document.querySelector('[data-selftest-run]');
              if (!btn) return {error: 'нет кнопки самопроверки'};
              btn.click();
              for (let i = 0; i < 120; i++) {
                const r = window.__FRONTIER_SELFTEST_REPORT__;
                if (r) return r;
                await new Promise(res => setTimeout(res, 100));
              }
              return {error: 'отчёт самопроверки не появился'};
            }"""
            )
            if (selftest.get("error")
                    or selftest.get("overall_status") != "PASS"
                    or len(selftest.get("steps", [])) != 5
                    or selftest.get("errors")):
                errors.append(f"самопроверка UI: {selftest}")

            browser.close()
    finally:
        server.shutdown()
        thread.join(timeout=5)

    if errors:
        print("ZERO_SERVER_E2E_FAIL")
        for e in errors:
            print(" -", e)
        return 1
    print("ZERO_SERVER_E2E_OK: 5 docs, 32 fronts in JS, both fetch styles, IndexedDB, SW, offline badge")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.parse_args()
    sys.exit(check())
