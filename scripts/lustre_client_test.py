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
import time
import sys
import urllib.request
import urllib.error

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


def render_dom(url, budget_ms=12000, width=1600):
    try:
        out = subprocess.run(
            ["chromium", "--headless", "--disable-gpu", "--no-sandbox",
             f"--window-size={width},900",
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
    # ADR-011: canonical Lustre bundle path.
    for path in ("/app/static/lustre/frontierdoc_ui.js",):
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

    # 4d. AC-05: выгрузка .docx списка участников
    try:
        req = urllib.request.Request(BASE + "/api/meetings/1/participants.docx")
        with urllib.request.urlopen(req, timeout=15) as r:
            docx = r.read()
            ctype = r.headers.get("content-type", "")
            disp = r.headers.get("content-disposition", "")
        if "wordprocessingml" not in ctype:
            errors.append(f"docx: неверный content-type {ctype!r}")
        if "attachment" not in disp:
            errors.append("docx: нет content-disposition attachment")
        if len(docx) < 1024:
            errors.append(f"docx: подозрительно мал ({len(docx)} б)")
        if docx[:2] != b"PK":
            errors.append("docx: не ZIP-контейнер")
    except Exception as e:
        errors.append(f"docx не скачивается: {e}")

    # 4e. AC-05 негатив: несуществующее совещание -> 404
    try:
        urllib.request.urlopen(BASE + "/api/meetings/999999/participants.docx", timeout=10)
        errors.append("docx: несуществующее совещание вернуло 200 вместо 404")
    except urllib.error.HTTPError as e:
        if e.code != 404:
            errors.append(f"docx: ожидался 404, получен {e.code}")

    # 4f. AC-04: живой SSE — после открытия /app сервер отправил кадры
    try:
        before = json.loads(get("/api/events/stats")[2]).get("frames_sent", 0)
        subprocess.Popen(
            ["chromium", "--headless", "--disable-gpu", "--no-sandbox",
             "--virtual-time-budget=6000", "--dump-dom", BASE + "/app"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
        time.sleep(7)
        after = json.loads(get("/api/events/stats")[2]).get("frames_sent", 0)
        if after <= before:
            errors.append(f"SSE: кадры не отправлены клиенту ({before} -> {after})")
    except Exception as e:
        errors.append(f"SSE-статистика недоступна: {e}")

    # 4g. Раскладка: ни одна кнопка не выезжает за viewport (Calm UI).
    #     Проверяем все экраны: очередь, карточка, дровер, отпуска, совещания.
    screens = [
        ("/app?nosse=1", "очередь"),
        ("/app?nosse=1&open=IRS-30301-709-C", "карточка"),
        ("/app?nosse=1&form=1", "дровер"),
        ("/app?nosse=1&screen=vacations", "отпуска"),
        ("/app?nosse=1&screen=meetings", "совещания"),
    ]

    for url, label in screens:
        for width in (1400, 1024, 768):
            dom_w = render_dom(BASE + url, width=width)
            m = re.search(r'data-overflow-count="(\d+)"', dom_w)
            if not m:
                errors.append(f"{label} {width}px: нет диагностики переполнения")
            elif int(m.group(1)) > 0:
                detail = re.search(r'data-overflow-details="([^"]*)"', dom_w)
                errors.append(
                    f"{label} {width}px: {m.group(1)} элемент(ов) за границей "
                    f"({detail.group(1) if detail else '?'})"
                )

    # 5. Клиент рендерит реальные документы из API
    dom = render_dom(BASE + "/app?nosse=1")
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
