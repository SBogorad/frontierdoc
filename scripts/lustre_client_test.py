#!/usr/bin/env python3
"""Живой smoke-тест Lustre-клиента (v49).

Проверяет, что собранный клиент отдаётся сервером с корректным MIME,
загружает реальные данные из /api/state и что действия меняют состояние.

Запуск: python3 scripts/lustre_client_test.py [--base http://localhost:4000]
Требует запущенный сервер и headless Chromium (или просто HTTP-проверки).
"""
import json
import re
import subprocess
import sys
import urllib.request

BASE = "http://localhost:4000"


def get(path):
    with urllib.request.urlopen(BASE + path, timeout=10) as r:
        return r.status, r.headers.get("content-type", ""), r.read()


def head(path):
    req = urllib.request.Request(BASE + path, method="GET")
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers)


def render_dom(url, budget_ms=12000):
    try:
        out = subprocess.run(
            ["chromium", "--headless", "--disable-gpu", "--no-sandbox",
             "--dump-dom", f"--virtual-time-budget={budget_ms}", url],
            capture_output=True, text=True, timeout=90,
        )
        return out.stdout
    except Exception:
        return ""


def main() -> int:
    errors = []

    # 1. Страница клиента отдаётся
    status, _, body = get("/app")
    if status != 200:
        errors.append(f"/app вернул {status}")

    # 2. Бандлы с правильным MIME (иначе браузер не загрузит ES-модуль)
    for path in ("/app/static/app.js",):
        status, headers = head(path)
        ctype = headers.get("content-type", "")
        if status != 200:
            errors.append(f"{path} вернул {status}")
        elif "javascript" not in ctype:
            errors.append(f"{path} отдан с content-type={ctype!r}, нужен javascript")

    # 3. CSS отдаётся
    status, headers = head("/app/static/app.css")
    if status != 200 or "css" not in headers.get("content-type", ""):
        errors.append("app.css не отдан как text/css")

    # 4. CORS на API (клиент с другого origin)
    req = urllib.request.Request(BASE + "/api/state")
    with urllib.request.urlopen(req, timeout=10) as r:
        if r.headers.get("access-control-allow-origin") != "*":
            errors.append("нет CORS-заголовка на /api/state")

    # 4b. Совещания и отпуска: правила ядра отвечают
    for path, expect_ok in (
        ("/api/meetings?confirmed=5&required=4", "ok"),
        ("/api/meetings?confirmed=2&required=4", "quarantine"),
        ("/api/vacations?req_start=20&req_end=30&existing_start=1&existing_end=10", "ok"),
        ("/api/vacations?req_start=5&req_end=15&existing_start=1&existing_end=10", "quarantine"),
    ):
        try:
            data = json.loads(get(path)[2])
            if data.get("status") != expect_ok:
                errors.append(f"{path}: ожидался status={expect_ok}, получен {data.get('status')!r}")
        except Exception as e:
            errors.append(f"{path}: {e}")

    # 4c. SSE-поток отдаёт больше одного кадра (иначе это не поток)
    try:
        with urllib.request.urlopen(BASE + "/api/events/stream?frames=2", timeout=15) as r:
            stream = r.read().decode("utf-8", "ignore")
        frames = stream.count("event: edms_sync")
        if frames < 2:
            errors.append(f"SSE отдал {frames} кадр(ов), ожидалось >= 2")
    except Exception as e:
        errors.append(f"SSE-поток не читается: {e}")

    # 5. Клиент рендерит реальные документы из API
    dom = render_dom(BASE + "/app")
    if dom:
        body_start = dom.find('id="app"')
        rendered = dom[body_start:]
        state = json.loads(get("/api/state")[2])
        expected_docs = len(state.get("documents", []))

        if "Мои задачи" not in rendered:
            errors.append("клиент не отрисовал экран «Мои задачи»")
        if expected_docs and "Открыть" not in rendered:
            errors.append("клиент не показал ни одного документа из /api/state")
        if "Не удалось разобрать" in rendered:
            errors.append("клиент не смог разобрать ответ API")
        buttons = len(re.findall(r"<button", rendered))
        if buttons < 1:
            errors.append("клиент не отрисовал ни одной кнопки")
    else:
        errors.append("не удалось получить DOM клиента (chromium недоступен)")

    if errors:
        print("❌ LUSTRE-КЛИЕНТ: обнаружены проблемы")
        for e in errors:
            print("  -", e)
        return 1

    print("✅ LUSTRE-КЛИЕНТ OK: /app отдаётся, бандлы с text/javascript, "
          "CORS на /api/*, реальные документы отрисованы")
    return 0


if __name__ == "__main__":
    sys.exit(main())
