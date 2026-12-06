#!/usr/bin/env python3
"""Проактивный гейт дублирующих атрибутов class в priv/ui/*.html (v66.4.1).

Повтор ``class=`` в одном старт-теге браузер/браузероподобный парсер тихо
пропускает: верстка расходится с намерением, а CI это не ловит.
Гейт парсит старт-теги регуляркой, считает ``class=`` без учёта регистра,
печатает ``файл:строка:тег`` (тег обрезан до 160 символов) и падает с кодом 2.
Исправление HTML — зона владельца UI, этот гейт только диагностирует.

    python3 scripts/verify_ui_attribute_duplicates.py --root .
    python3 scripts/verify_ui_attribute_duplicates.py --self-test
"""
from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TAG_RE = re.compile(r"<([A-Za-z][A-Za-z0-9:-]*)\b[^>]*>")
CLASS_ATTR_RE = re.compile(r"(?i)(?<![\w:-])class\s*=")
MAX_TAG_LEN = 160


def _truncate(tag: str) -> str:
    if len(tag) <= MAX_TAG_LEN:
        return tag
    return tag[: MAX_TAG_LEN - 3] + "..."


def check_file(path: Path, root: Path) -> list[str]:
    """Вернуть строки ``относительный_путь:номер:тег`` для битых тегов."""
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        return [f"{path}: не читается: {exc}"]
    findings: list[str] = []
    rel = path.relative_to(root).as_posix()
    for match in TAG_RE.finditer(text):
        tag = match.group(0)
        if len(CLASS_ATTR_RE.findall(tag)) < 2:
            continue
        lineno = text.count("\n", 0, match.start()) + 1
        findings.append(f"{rel}:{lineno}:{_truncate(tag)}")
    return findings


def check_root(root: Path) -> list[str]:
    ui_dir = root / "priv" / "ui"
    if not ui_dir.is_dir():
        return []
    findings: list[str] = []
    for html in sorted(ui_dir.glob("*.html")):
        findings.extend(check_file(html, root))
    return findings


def self_test() -> int:
    total = 2
    passed = 0
    with tempfile.TemporaryDirectory(prefix="ui-attr-dup-selftest-") as td:
        root = Path(td)
        ui = root / "priv" / "ui"
        ui.mkdir(parents=True)
        bad = ui / "bad.html"
        good = ui / "good.html"
        bad.write_text('<button class="a" class="b">BAD</button>\n', encoding="utf-8")
        good.write_text('<button class="a b">OK</button>\n<div CLASS="x"></div>\n', encoding="utf-8")

        found_bad = check_root(root)
        hit = any("bad.html:1:" in item and "class" in item for item in found_bad)
        print(f"{'RED_OK' if hit else 'MISS'} M1 дублирующий class: {found_bad}")
        passed += int(hit)

        bad.unlink()
        found_good = check_root(root)
        ok = not found_good
        print(f"{'GREEN_OK' if ok else 'GREEN_FAIL'} G1 один class: {found_good}")
        passed += int(ok)

    if passed != total:
        print(f"UI_ATTR_DUP_SELF_TEST_FAIL passed={passed}/{total}", file=sys.stderr)
        return 1
    print(f"UI_ATTR_DUP_SELF_TEST_PASS passed={passed}/{total}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Гейт дублирующих class в priv/ui/*.html")
    ap.add_argument("--root", type=Path, default=ROOT, help="корень проекта")
    ap.add_argument("--self-test", action="store_true", help="RED→GREEN на временных HTML")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    root = args.root.resolve()
    ui_dir = root / "priv" / "ui"
    if not ui_dir.is_dir():
        print(f"UI_ATTR_DUP_SKIP reason=каталог {ui_dir} отсутствует")
        return 0
    findings = check_root(root)
    if findings:
        print(f"UI_ATTR_DUP_FAIL findings={len(findings)}")
        for item in findings:
            print("  " + item)
        return 2
    print("UI_ATTR_DUP_PASS дублирующих class в priv/ui/*.html нет")
    return 0


if __name__ == "__main__":
    sys.exit(main())
