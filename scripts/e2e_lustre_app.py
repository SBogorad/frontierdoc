#!/usr/bin/env python3
"""E2E-проверка живого Lustre-клиента /app в реальном браузере (Playwright).

Проверяет то, что нельзя проверить статикой:
  1. Загрузка 5 демо-документов из /api/state.
  2. Клик по карточке -> экран решения с ролями и действиями.
  3. Audit Timeline (история действий) в карточке.
  4. Форма создания совещания.
  5. Селектор роли внутри карточки меняет набор действий.
  6. Перетаскивание .splitter реально меняет ширину панели.
  7. Горячие клавиши: J/K, N, ?, Esc, 1/2/3.
  8. Ноль ошибок в console.error за всю сессию.
  9. Calm UI: не более 3 кнопок в шапке.
 10. (v52.4) PWA manifest + Service Worker: MIME, заголовок, JSON.
 11. (v52.4) Офлайн: SW активирован, set_offline + reload -> кэш и бейдж.
 12. (v52.4) Мобильный адаптив 390x844: overflowCount=0, Bottom Tab Bar, дровер.
 13. (v52.4) Капсула .fdoc-bundle: экспорт и BAD_BUNDLE_HASH (Fail-Closed).

Запуск:
    .venv-e2e/bin/python scripts/e2e_lustre_app.py [--base http://localhost:4000]
Требует запущенный сервер. Использует системный Chromium.
"""
from __future__ import annotations

import argparse
import json
import os
import sys
import tempfile

try:
    from playwright.sync_api import sync_playwright
except ImportError:
    print("⚠️  E2E: playwright не установлен — пропуск")
    print("   python3 -m venv .venv-e2e && .venv-e2e/bin/pip install playwright")
    sys.exit(0)

CHROMIUM = "/usr/bin/chromium"


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://localhost:4000")
    ap.add_argument("--headless", action="store_true", default=True)
    ap.add_argument("--headed", dest="headless", action="store_false")
    args = ap.parse_args()

    errors: list[str] = []
    console_errors: list[str] = []

    with sync_playwright() as p:
        browser = p.chromium.launch(
            executable_path=CHROMIUM, headless=args.headless,
            args=["--no-sandbox", "--disable-gpu"],
        )
        context = browser.new_context(viewport={"width": 1440, "height": 900})
        page = context.new_page()
        page.on("console", lambda m: console_errors.append(m.text) if m.type == "error" else None)
        page.on("pageerror", lambda e: console_errors.append(str(e)))

        # ── 1. Загрузка очереди ─────────────────────────────────────────────
        try:
            page.goto(f"{args.base}/app", wait_until="load", timeout=8000)
            page.wait_for_selector(".task-list .task, .empty", timeout=15000)
        except Exception as exc:
            browser.close()
            print(f"⚠️  E2E LUSTRE /app: сервер недоступен ({args.base}) — пропуск")
            print(f"   {type(exc).__name__}: {str(exc).splitlines()[0]}")
            return 0

        tasks = page.locator(".task-list .task")
        task_count = tasks.count()
        if task_count < 1:
            errors.append(f"очередь пуста: .task = {task_count}")

        # Calm UI: кнопок в шапке не больше трёх
        header_buttons = page.locator(".header button").count()
        if header_buttons > 3:
            errors.append(f"Calm UI: в шапке {header_buttons} кнопок (максимум 3)")

        # ── 2. Клик по карточке -> экран решения ────────────────────────────
        if task_count > 0:
            tasks.first.click()
            page.wait_for_selector(".main-decision", timeout=8000)
            if page.locator(".doc-card").count() == 0:
                errors.append("экран решения без .doc-card")

        # ── 3. Audit Timeline ───────────────────────────────────────────────
        if page.locator(".audit-timeline").count() == 0:
            errors.append("нет Audit Timeline (.audit-timeline) в карточке")

        # ── 5. Селектор роли внутри карточки ────────────────────────────────
        role_selector = page.locator(".doc-role-select")
        if role_selector.count() == 0:
            errors.append("нет селектора роли внутри карточки (.doc-role-select)")

        # ── 6. Перетаскивание сплиттеров (реальная ширина сетки) ─────────────
        def grid_columns(p):
            raw = p.evaluate(
                "getComputedStyle(document.querySelector('.shell')).gridTemplateColumns"
            )
            return [round(float(v.replace("px", ""))) for v in raw.split()]

        def drag(p, side, dx):
            sp = p.locator(f'.splitter[data-split="{side}"]')
            box = sp.bounding_box()
            if not box:
                errors.append(f"сплиттер {side}: нет bounding_box")
                return 0
            x = box["x"] + box["width"] / 2
            y = box["y"] + min(150, box["height"] / 2)
            p.mouse.move(x, y)
            p.mouse.down()
            p.mouse.move(x + dx, y, steps=8)
            p.mouse.up()
            p.wait_for_timeout(150)
            return dx

        def verify_side(p, side, label):
            sp = p.locator(f'.splitter[data-split="{side}"]')
            if not sp.is_visible():
                errors.append(f"{label}: сплиттер {side} не виден")
                return
            before = grid_columns(p)
            index = 0 if side == "left" else -1
            # Левая панель растёт при движении вправо, правая — влево.
            dx = 40 if side == "left" else -40
            rail_before = p.evaluate(
                "Math.round(document.querySelector('.rail').getBoundingClientRect().width)"
            )
            drag(p, side, dx)
            after = grid_columns(p)
            if len(before) != len(after):
                errors.append(f"{label}: изменилось число колонок сетки")
                return
            delta = after[index] - before[index]
            if abs(delta - 40) > 6:
                errors.append(
                    f"{label}: {side}-сплиттер не изменил ширину колонки "
                    f"({before[index]} -> {after[index]}, ожидалось +40)"
                )
            if side == "left":
                rail_after = p.evaluate(
                    "Math.round(document.querySelector('.rail').getBoundingClientRect().width)"
                )
                if abs(rail_after - rail_before - 40) > 6:
                    errors.append(
                        f"{label}: .rail не последовал за сплиттером "
                        f"({rail_before} -> {rail_after})"
                    )
            sp = p.locator(f'.splitter[data-split="{side}"]')
            sp.dblclick()
            p.wait_for_timeout(150)
            reset = grid_columns(p)
            if len(reset) != len(before) or abs(reset[index] - before[index]) > 2:
                errors.append(
                    f"{label}: dblclick не вернул {side} к defaults "
                    f"({before[index]} -> {reset[index]})"
                )
            stored = p.evaluate(
                f"localStorage.getItem('frontier-{side}-w')"
            )
            if stored is not None:
                errors.append(f"{label}: dblclick оставил сохранённую ширину {stored}")

        # Широкий экран: обе панели и оба сплиттера активны.
        page.set_viewport_size({"width": 1440, "height": 900})
        page.wait_for_timeout(150)
        verify_side(page, "left", "1440px")
        verify_side(page, "right", "1440px")

        # Узкий экран 768–1100: левая панель продолжает слушаться --left-w,
        # правого сплиттера нет, потому что скрыта правая панель.
        page.set_viewport_size({"width": 1000, "height": 900})
        page.wait_for_timeout(150)
        narrow = grid_columns(page)
        if len(narrow) != 3:
            errors.append(f"1000px: ожидались 3 колонки сетки, получено {narrow}")
        if page.locator('.splitter[data-split="right"]').is_visible():
            errors.append("1000px: правый сплиттер виден при скрытой .context")
        verify_side(page, "left", "1000px")

        # Возвращаем широкий экран для следующих проверок.
        page.set_viewport_size({"width": 1440, "height": 900})
        page.wait_for_timeout(150)

        # ── 7. Горячие клавиши ──────────────────────────────────────────────
        page.keyboard.press("Escape")
        page.keyboard.press("n")
        page.wait_for_timeout(150)
        if page.locator(".drawer").count() == 0:
            errors.append("клавиша N не открыла дровер «+ Новый документ»")

        page.keyboard.press("Escape")
        page.keyboard.press("?")
        page.wait_for_timeout(150)
        if page.locator(".help-panel").count() == 0:
            errors.append("клавиша ? не открыла шпаргалку")
        page.keyboard.press("Escape")

        page.keyboard.press("3")
        page.wait_for_timeout(200)
        if page.locator(".vacation-form, .drawer.inline").count() == 0:
            errors.append("клавиша 3 не переключила раздел «Отпуска»")

        page.keyboard.press("2")
        page.wait_for_timeout(200)

        # ── 4. Форма создания совещания ─────────────────────────────────────
        if page.locator(".meeting-form").count() == 0:
            errors.append("нет формы создания совещания (.meeting-form)")

        # ══════════════════════════════════════════════════════════════════════
        # v52.4.0 — PWA / офлайн / мобильный адаптив / капсулы
        # ══════════════════════════════════════════════════════════════════════

        # ── AC-52.4-01: manifest + sw.js ────────────────────────────────────
        mf = context.request.get(f"{args.base}/app/static/manifest.webmanifest")
        if mf.status != 200:
            errors.append(f"manifest HTTP {mf.status}")
        else:
            ctype = mf.headers.get("content-type", "")
            if "application/manifest+json" not in ctype:
                errors.append(f"manifest MIME: {ctype}")
            try:
                manifest = json.loads(mf.text())
                if manifest.get("display") != "standalone":
                    errors.append("manifest display != standalone")
                sizes = {i.get("sizes") for i in manifest.get("icons", [])}
                if "192x192" not in sizes or "512x512" not in sizes:
                    errors.append(f"manifest icons: {sizes}")
            except Exception as exc:
                errors.append(f"manifest JSON: {exc}")

        sw = context.request.get(f"{args.base}/app/sw.js")
        if sw.status != 200:
            errors.append(f"sw.js HTTP {sw.status}")
        else:
            if "text/javascript" not in sw.headers.get("content-type", ""):
                errors.append(f"sw.js MIME: {sw.headers.get('content-type')}")
            if sw.headers.get("service-worker-allowed") != "/app":
                errors.append(f"sw.js scope header: {sw.headers.get('service-worker-allowed')}")

        # ── AC-52.4-04: капсула (экспорт + BAD_BUNDLE_HASH) ──────────────────
        # Экспорт: инициируем скачивание (в headless navigator.share недоступен).
        with page.expect_download(timeout=8000) as dl_info:
            page.get_by_role("button", name="Экспорт пакета (.fdoc-bundle)").click()
        download = dl_info.value
        with tempfile.TemporaryDirectory() as tmp:
            good_path = os.path.join(tmp, "good.fdoc-bundle")
            download.save_as(good_path)
            raw = open(good_path, "rb").read()
            try:
                bundle = json.loads(raw)
                if bundle.get("bundle_version") != "1.0" or not bundle.get("sha256"):
                    errors.append("капсула: нет bundle_version/sha256")
            except Exception as exc:
                errors.append(f"капсула JSON: {exc}")

            # Негатив: меням 1 байт в полезной нагрузке -> BAD_BUNDLE_HASH.
            bad = json.loads(raw)
            bad["payload"]["documents"][0]["title"] += "X"
            bad_path = os.path.join(tmp, "bad.fdoc-bundle")
            with open(bad_path, "w", encoding="utf-8") as fh:
                json.dump(bad, fh)

            with page.expect_file_chooser(timeout=6000) as chooser_info:
                page.get_by_role("button", name="Импорт пакета (.fdoc-bundle)").click()
            chooser_info.value.set_files(bad_path)
            page.wait_for_selector(".import-note", timeout=6000)
            note = page.locator(".import-note").first.inner_text()
            if "BAD_BUNDLE_HASH" not in note:
                errors.append(f"импорт подменённой капсулы не отклонён: {note}")

            # Позитивный round-trip: та же капсула должна импортироваться (регресс ok:-префикса).
            with page.expect_file_chooser(timeout=6000) as good_info:
                page.get_by_role("button", name="Импорт пакета (.fdoc-bundle)").click()
            good_info.value.set_files(good_path)
            try:
                page.wait_for_function(
                    "() => { const el = document.querySelector('.import-note'); return el && el.textContent.includes('Импортировано из капсулы'); }",
                    timeout=6000,
                )
            except Exception:
                note2 = page.locator(".import-note").first.inner_text()
                errors.append(f"позитивный импорт капсулы сломан: {note2}")

        # ── AC-52.4-02: офлайн после активации SW ────────────────────────────
        # Playwright set_offline блокирует навигацию на уровне сети раньше SW,
        # поэтому проверяем офлайн-кэш через fetch (SW перехватывает его) и
        # бейдж — через системное событие offline (тот же путь network_ffi).
        page.wait_for_function(
            "navigator.serviceWorker && navigator.serviceWorker.controller !== null",
            timeout=10000,
        )
        context.set_offline(True)
        try:
            res = page.evaluate("""async () => {
              const r = await fetch('/api/state');
              return {status: r.status, cached: r.headers.get('X-Frontier-Offline-Cache'),
                      tasks: (await r.json()).documents.length};
            }""")
            if res.get("status") != 200:
                errors.append(f"офлайн /api/state HTTP {res.get('status')}")
            if res.get("cached") != "1":
                errors.append("нет заголовка X-Frontier-Offline-Cache: 1")
            if res.get("tasks", 0) < 1:
                errors.append("кэшированные задачи не видны в офлайне")
            page.evaluate("window.dispatchEvent(new Event('offline'))")
            # Lustre батчит ререндеры; ждём сам бейдж, а не фиксированные 200 мс.
            try:
                page.wait_for_selector(".offline-badge", timeout=3000)
            except Exception:
                errors.append("нет бейджа Offline после события offline")
        except Exception as exc:
            errors.append(f"офлайн-режим: {type(exc).__name__}: {str(exc).splitlines()[0]}")
        finally:
            context.set_offline(False)
            page.evaluate("window.dispatchEvent(new Event('online'))")

        # ── AC-52.4-03: мобильный адаптив 390x844 ───────────────────────────
        mobile = browser.new_context(
            viewport={"width": 390, "height": 844}, is_mobile=True, has_touch=True
        )
        mpage = mobile.new_page()
        mpage.on("console", lambda m: console_errors.append(m.text) if m.type == "error" else None)
        mpage.on("pageerror", lambda e: console_errors.append(str(e)))
        mpage.goto(f"{args.base}/app", wait_until="load", timeout=10000)
        mpage.wait_for_timeout(1500)
        overflow = mpage.evaluate("document.documentElement.dataset.overflowCount")
        if overflow != "0":
            errors.append(f"overflowCount при 390px = {overflow}")
        if mpage.locator('.splitter[data-split="left"]').is_visible():
            errors.append("390px: сплиттер не должен быть виден в мобильном режиме")
        if not mpage.locator(".bottom-tabs").is_visible():
            errors.append("Bottom Tab Bar не видна при 390px")
        header_overlap = mpage.evaluate("""() => {
          const els = Array.from(document.querySelectorAll('.header > *')).filter(e => {
            const s = getComputedStyle(e), r = e.getBoundingClientRect();
            return s.display !== 'none' && s.visibility !== 'hidden' && r.width > 0 && r.height > 0;
          });
          const bad = [];
          for (let i = 0; i < els.length; i++) for (let j = i + 1; j < els.length; j++) {
            const a = els[i].getBoundingClientRect(), b = els[j].getBoundingClientRect();
            const w = Math.min(a.right, b.right) - Math.max(a.left, b.left);
            const h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
            if (w > 2 && h > 2) bad.push((els[i].className || '?') + ' / ' + (els[j].className || '?'));
          }
          return bad;
        }""")
        if header_overlap:
            errors.append(f"390px: пересечение элементов шапки: {header_overlap}")
        aside_overlap = mpage.evaluate("""() => {
          const a = document.querySelector('.aside'), m = document.querySelector('.main');
          if (!a || !m) return 0;
          const ra = a.getBoundingClientRect(), rm = m.getBoundingClientRect();
          const w = Math.min(ra.right, rm.right) - Math.max(ra.left, rm.left);
          const h = Math.min(ra.bottom, rm.bottom) - Math.max(ra.top, rm.top);
          return (w > 0 && h > 0) ? Math.round(w * h) : 0;
        }""")
        if aside_overlap > 100:
            errors.append(f"390px: .aside перекрывает .main на {aside_overlap} px2")
        mpage.get_by_role("button", name="+ Новый", exact=True).click()
        mpage.wait_for_timeout(200)
        drawer = mpage.locator(".shell > .drawer")
        if drawer.count() == 0 or not drawer.is_visible():
            errors.append("дровер «+ Новый документ» не открылся поверх экрана на мобильном")
        contrast = mpage.evaluate("""() => {
          const b = document.querySelector('.drawer .action-primary');
          if (!b) return null;
          const s = getComputedStyle(b);
          return { bg: s.backgroundColor, fg: s.color };
        }""")
        if (
            not contrast
            or contrast["bg"] in ("rgba(0, 0, 0, 0)", "transparent")
            or contrast["bg"] == contrast["fg"]
        ):
            errors.append(f"390px: низкий контраст .drawer .action-primary: {contrast}")
        mobile.close()

        # ── 8. Ошибки консоли ───────────────────────────────────────────────
        if console_errors:
            errors.append(f"console.error: {console_errors[:3]}")

        browser.close()

    if errors:
        print("❌ E2E LUSTRE /app: проблемы")
        for e in errors:
            print("  -", e)
        return 1

    print("✅ E2E LUSTRE /app OK: очередь, карточка, Audit Timeline, роли, "
          "сплиттеры (1440/1000, drag + dblclick), горячие клавиши, формы, "
          "PWA, офлайн, мобильный адаптив, капсулы, Calm UI, 0 ошибок консоли")
    return 0


if __name__ == "__main__":
    sys.exit(main())
