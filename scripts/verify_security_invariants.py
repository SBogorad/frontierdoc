#!/usr/bin/env python3
"""Гейт «инвариант безопасности ↔ негативный тест» (ставка 2 плана развития).

Проверяет по каталогу FrontierDoc.Security.Invariants:
  * идентификаторы уникальны, у каждого инварианта есть test_modules и
    negative_markers;
  * каждый тестовый модуль инварианта существует в test/;
  * каждый negative_marker встречается хотя бы в одном из исходников этих
    модулей (негативный сценарий действительно написан);
  * каждый id, объявленный в тестах через `@invariants`, присутствует в
    каталоге, а модуль, объявивший id, входит в test_modules этого инварианта
    (нет «сирот» и нет расхождений в обе стороны).

Выход: SECURITY_INVARIANTS_PASS ... (exit 0) либо SECURITY_INVARIANTS_FAIL ...
с перечнем проблем (exit 1).
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TEST_DIR = ROOT / "test"
MODULE_RE = re.compile(r"defmodule\s+([A-Z][\w.]+)\s+do")
ATTR_RE = re.compile(r"@invariants\s*\[([^\]]*)\]", re.S)
ID_RE = re.compile(r'"([A-Z][A-Z0-9]*-\d+)"')


def load_catalog() -> dict:
    env = dict(os.environ)
    env["MIX_ENV"] = "test"
    proc = subprocess.run(
        ["mix", "run", "--no-start", "-e", "IO.puts(FrontierDoc.Security.Invariants.to_json())"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        env=env,
    )
    if proc.returncode != 0:
        raise SystemExit(f"SECURITY_INVARIANTS_FAIL catalog_unavailable rc={proc.returncode}\n{proc.stderr[-800:]}")
    out = proc.stdout
    start = out.find("{")
    if start < 0:
        raise SystemExit("SECURITY_INVARIANTS_FAIL catalog_empty")
    return json.loads(out[start:])


def module_sources() -> dict[str, list[tuple[Path, str]]]:
    found: dict[str, list[tuple[Path, str]]] = {}
    for path in sorted(TEST_DIR.rglob("*.exs")):
        src = path.read_text(encoding="utf-8", errors="replace")
        for match in MODULE_RE.finditer(src):
            found.setdefault(match.group(1), []).append((path, src))
    return found


def declared_ids(sources: dict[str, list[tuple[Path, str]]]) -> dict[str, set[str]]:
    ids: dict[str, set[str]] = {}
    for module, entries in sources.items():
        for _path, src in entries:
            for attr in ATTR_RE.finditer(src):
                for inv_id in ID_RE.findall(attr.group(1)):
                    ids.setdefault(inv_id, set()).add(module)
    return ids


def main() -> int:
    catalog = load_catalog()
    invariants = catalog.get("invariants", [])
    sources = module_sources()
    declared = declared_ids(sources)
    problems: list[str] = []

    seen: set[str] = set()
    for inv in invariants:
        inv_id = inv.get("id", "<без id>")
        if inv_id in seen:
            problems.append(f"{inv_id}: дубликат id в каталоге")
        seen.add(inv_id)

        modules = inv.get("test_modules") or []
        markers = inv.get("negative_markers") or []
        if not modules:
            problems.append(f"{inv_id}: пустой test_modules")
        if not markers:
            problems.append(f"{inv_id}: пустой negative_markers")

        texts: list[str] = []
        for module in modules:
            entries = sources.get(module)
            if not entries:
                problems.append(f"{inv_id}: тестовый модуль {module} не найден в test/")
                continue
            texts.extend(src for _path, src in entries)

        for marker in markers:
            if texts and not any(marker in text for text in texts):
                problems.append(f"{inv_id}: маркер '{marker}' отсутствует в исходниках {modules}")

    # Обратная сверка: объявленные в тестах id существуют и модуль входит в каталог.
    for inv_id, modules in sorted(declared.items()):
        inv = next((i for i in invariants if i.get("id") == inv_id), None)
        if inv is None:
            problems.append(f"{inv_id}: объявлен в тестах, но отсутствует в каталоге (сирота)")
            continue
        for module in sorted(modules):
            if module not in (inv.get("test_modules") or []):
                problems.append(f"{inv_id}: модуль {module} объявил инвариант, но не входит в test_modules каталога")

    orphans = len([i for i in declared if i not in seen])
    if problems:
        print("SECURITY_INVARIANTS_FAIL " + f"problems={len(problems)}")
        for line in problems:
            print("  - " + line)
        return 1

    print(
        "SECURITY_INVARIANTS_PASS "
        f"schema={catalog.get('schema')} invariants={len(invariants)} "
        f"modules={len({m for i in invariants for m in i.get('test_modules', [])})} "
        f"markers={sum(len(i.get('negative_markers', [])) for i in invariants)} "
        f"declared_in_tests={len(declared)} orphan_ids={orphans}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
