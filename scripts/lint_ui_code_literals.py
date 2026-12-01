#!/usr/bin/env python3
"""Линтер рукописных литералов кодов Слоя I в UI (внешний аудит, №466–№469).

Зачем: `priv/ui/index.html` содержит рукописные копии кодов нарушений и
собственную `verifyGleamFrontiers` вместо вызовов скомпилированных Gleam-функций.
Такие копии расходятся со Слоем I и не ловятся тестами.

Режимы:
  * по умолчанию — **report-only**: печатает нарушения и сводку, код возврата 0;
  * `--strict` — Fail-Closed: ненулевой код возврата, если литералы найдены;
  * `--control-mutation` — самопроверка линтера: берёт эталон кодов из Слоя I,
    добавляет один литерал в копию `index.html` в памяти и требует, чтобы линтер
    его поймал. Это гарантирует, что линтер не «зелёный по пустоте».

Коды берутся из `src/frontier_rules/frontiers/*.gleam` (`regulation_code: "..."`),
то есть единственным источником истины остаётся Слой I (ADR-001, только чтение).
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
UI_HTML = ROOT / "priv" / "ui" / "index.html"
FRONTIERS = ROOT / "src" / "frontier_rules" / "frontiers"

CODE_RE = re.compile(r'regulation_code:\s*"([A-Z0-9][A-Z0-9-]*)"')


def layer1_codes() -> set[str]:
    codes: set[str] = set()
    for path in sorted(FRONTIERS.glob("*.gleam")):
        for match in CODE_RE.finditer(path.read_text(encoding="utf-8")):
            codes.add(match.group(1))
    return codes


def find_literals(text: str, codes: set[str]) -> dict[str, int]:
    """Считаем только КАВЫЧЕЧНЫЕ литералы: подстрочные вхождения
    (`UIC-IRS-30301` внутри `UIC-IRS-30301-LINK`) долгом не являются и
    раньше завышали оценку в 14 раз."""
    found: dict[str, int] = {}
    for code in codes:
        count = len(re.findall(r'"' + re.escape(code) + r'"', text))
        if count:
            found[code] = count
    return found


def find_substring_occurrences(text: str, codes: set[str]) -> int:
    """Справочная метрика (подстроки), печатается отдельно и не блокирует."""
    return sum(len(re.findall(re.escape(code), text)) for code in codes)


def main() -> int:
    ap = argparse.ArgumentParser(description="Линтер литералов кодов Слоя I в UI")
    ap.add_argument("--strict", action="store_true", help="Fail-Closed при найденных литералах")
    ap.add_argument("--control-mutation", action="store_true", help="Самопроверка линтера")
    ap.add_argument("--html", default=str(UI_HTML))
    args = ap.parse_args()

    if not Path(args.html).is_file():
        print(f"UI_LITERAL_LINT_FAIL: нет {args.html}")
        return 2

    codes = layer1_codes()
    if not codes:
        print("UI_LITERAL_LINT_FAIL: не найдено ни одного regulation_code в Слое I")
        return 2

    text = Path(args.html).read_text(encoding="utf-8")
    found = find_literals(text, codes)

    if args.control_mutation:
        sentinel = sorted(codes)[0]
        mutated = text + f'\n<script>var __m = "{sentinel}";</script>\n'
        caught = sentinel in find_literals(mutated, codes)
        print(f"CONTROL_MUTATION: литерал {sentinel} {'пойман' if caught else 'НЕ пойман'}")
        if not caught:
            print("UI_LITERAL_LINT_FAIL: контрольная мутация не поймана — линтер бесполезен")
            return 1

    total = sum(found.values())
    substrings = find_substring_occurrences(text, codes)
    print(
        f"UI_LITERAL_LINT: кодов Слоя I — {len(codes)}, "
        f"уникальных кавычечных литералов — {len(found)}, вхождений — {total}, "
        f"подстрочных вхождений (справочно) — {substrings}"
    )
    for code, count in sorted(found.items(), key=lambda kv: (-kv[1], kv[0]))[:25]:
        print(f"  {code}: {count}")

    if args.strict and total:
        print("UI_LITERAL_LINT_FAIL: рукописные литералы кодов должны быть заменены вызовами Gleam")
        return 1
    if total:
        print("UI_LITERAL_LINT_WARN: литералы найдены (report-only); в --strict это отказ")
    return 0


if __name__ == "__main__":
    sys.exit(main())