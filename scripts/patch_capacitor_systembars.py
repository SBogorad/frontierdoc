#!/usr/bin/env python3
"""Гасим 3 × TypeError «Error injecting safe area CSS» на APK (отчёт «Пробника» №419).

Причина. Плагин Capacitor SystemBars вставляет в WebView скрипт:
    document.documentElement.style.setProperty("--safe-area-inset-*", "Npx")
и вызывает его из слушателя insets. На самых ранних событиях `document.documentElement`
ещё null, поэтому каждая из четырёх строк падает TypeError. Собственный try/catch
плагина это перехватывает и печатает console.error — отсюда «шум», который видит
приёмка уже 11 релизов подряд.

Что делаем. Добавляем null-guard ПЕРЕД setProperty и работаем через локальную
переменную. Поведение не меняется: у нас в CSS используются штатные
env(safe-area-inset-*), а не переменные --safe-area-inset-*, поэтому при пустом
documentElement инъекция и раньше фактически не срабатывала — она лишь шумела.

Скрипт идемпотентен: повторный запуск ничего не меняет. Возвращает 0, если
исходник уже содержит guard или успешно пропатчен; 1 — если файл не найден
(значит, у Capacitor изменился путь/код — тогда нужен ручной разбор).

Запуск: python3 scripts/patch_capacitor_systembars.py [--root PATH]
"""
import argparse
import re
import sys
from pathlib import Path

REL = "deploy/mobile/node_modules/@capacitor/android/capacitor/src/main/java/com/getcapacitor/plugin/SystemBars.java"

GUARDED = """                    try {
                      var el = document.documentElement;
                      if (el && el.style) {
                        el.style.setProperty("--safe-area-inset-top", "%dpx");
                        el.style.setProperty("--safe-area-inset-right", "%dpx");
                        el.style.setProperty("--safe-area-inset-bottom", "%dpx");
                        el.style.setProperty("--safe-area-inset-left", "%dpx");
                      }
                    } catch(e) { console.error('Error injecting safe area CSS:', e); }"""

ORIGINAL_RE = re.compile(
    r"try \{\s*\n"
    r"\s*document\.documentElement\.style\.setProperty\(\"--safe-area-inset-top\", \"%dpx\"\);\s*\n"
    r"\s*document\.documentElement\.style\.setProperty\(\"--safe-area-inset-right\", \"%dpx\"\);\s*\n"
    r"\s*document\.documentElement\.style\.setProperty\(\"--safe-area-inset-bottom\", \"%dpx\"\);\s*\n"
    r"\s*document\.documentElement\.style\.setProperty\(\"--safe-area-inset-left\", \"%dpx\"\);\s*\n"
    r"\s*\} catch\(e\) \{ console\.error\('Error injecting safe area CSS:', e\); \}"
)


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=".")
    args = ap.parse_args()

    path = Path(args.root).resolve() / REL
    if not path.is_file():
        print(f"SYSTEMBARS_PATCH_FAIL: нет файла {REL}", file=sys.stderr)
        print("  Выполните npm install / npx cap sync android и повторите.", file=sys.stderr)
        return 1

    text = path.read_text(encoding="utf-8")
    if "if (el && el.style)" in text:
        print("SYSTEMBARS_PATCH_OK: guard уже на месте (idempotent)")
        return 0

    patched, count = ORIGINAL_RE.subn(GUARDED, text)
    if count != 1:
        print(
            f"SYSTEMBARS_PATCH_FAIL: ожидался ровно 1 блок safe-area, найдено {count}. "
            "Код Capacitor изменился — нужен ручной разбор.",
            file=sys.stderr,
        )
        return 1

    path.write_text(patched, encoding="utf-8")
    print("SYSTEMBARS_PATCH_OK: добавлен null-guard перед setProperty")
    return 0


if __name__ == "__main__":
    sys.exit(main())
