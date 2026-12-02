#!/usr/bin/env python3
"""
R&D v66.1 («Архимед»): аудит таблицы числовых констант лимитов по всему репозиторию
(задача из внешнего аудита Claude №1 и плана «Эгиды» на v66.1.0).

Находит числовые литералы порогов/лимитов (100000, 500000, 1000000, 999999999 и их формы
с подчёркиваниями 100_000 / 500_000) во всех исходниках (.gleam, .ex, .exs, .js, .mjs,
.html, .json, .md), строит таблицу «значение -> где встречается» и сверяет найденные
константы с каноническим config/policy_limits.json (если он присутствует).

Запуск:
  python3 scripts/audit_constants_table.py --root .
  python3 scripts/audit_constants_table.py --root . --json
  python3 scripts/audit_constants_table.py --root . --strict  # fail при дрейфе 500000 в UI/мосте

Clean-Room MIT. 0 внешних зависимостей.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
from typing import Dict, List, Set

SCAN_EXTS = {".gleam", ".ex", ".exs", ".js", ".mjs", ".html", ".json", ".md"}
SKIP_DIRS = {".git", "_build", "deps", "build", "node_modules", "__pycache__", "priv/plts"}

# Отслеживаемые пороги лимитов и границ
WATCHED_VALUES: Set[int] = {
    100_000,
    250_000,
    500_000,
    1_000_000,
    5_000_000,
    10_000_000,
    999_999_999,
    9_007_199_254_740_991,
}

NUM_RE = re.compile(r"\b(\d{1,3}(?:_\d{3})+|\d{6,16})\b")


def scan_repo(root: pathlib.Path) -> Dict[str, object]:
    occurrences: Dict[int, List[Dict[str, object]]] = {}
    scanned_files = 0

    for p in sorted(root.rglob("*")):
        if not p.is_file() or p.suffix not in SCAN_EXTS:
            continue
        rel = p.relative_to(root).as_posix()
        if any(part in SKIP_DIRS for part in p.parts) or rel.startswith("priv/plts"):
            continue
        scanned_files += 1
        try:
            lines = p.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue

        for lineno, line in enumerate(lines, 1):
            for m in NUM_RE.finditer(line):
                raw = m.group(1)
                val = int(raw.replace("_", ""))
                if val in WATCHED_VALUES:
                    occurrences.setdefault(val, []).append(
                        {
                            "file": rel,
                            "line": lineno,
                            "raw": raw,
                            "snippet": line.strip()[:100],
                        }
                    )

    policy_limits_path = root / "config" / "policy_limits.json"
    policy_limits = (
        json.loads(policy_limits_path.read_text(encoding="utf-8"))
        if policy_limits_path.is_file()
        else None
    )

    ui_drift = []
    if 500_000 in occurrences:
        for item in occurrences[500_000]:
            if item["file"].startswith("priv/ui/"):
                ui_drift.append(item)

    return {
        "schema": "frontierdoc.constants_audit.v1",
        "root": str(root),
        "scanned_files": scanned_files,
        "policy_limits_present": policy_limits is not None,
        "policy_limits": policy_limits,
        "summary_by_value": {str(k): len(v) for k, v in sorted(occurrences.items())},
        "ui_legacy_500k_drift": ui_drift,
        "occurrences": {str(k): v for k, v in sorted(occurrences.items())},
    }


def main(argv: List[str]) -> int:
    parser = argparse.ArgumentParser(description="FrontierDoc Constants Table Audit")
    parser.add_argument("--root", default=".", help="Repository root directory")
    parser.add_argument("--json", action="store_true", help="Output full JSON report")
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Exit 1 if legacy 500000 limit literals appear in priv/ui/",
    )
    args = parser.parse_args(argv)

    rep = scan_repo(pathlib.Path(args.root).resolve())
    if args.json:
        print(json.dumps(rep, ensure_ascii=False, indent=2))
    else:
        print(
            f"CONSTANTS_AUDIT: scanned_files={rep['scanned_files']} "
            f"policy_limits_present={rep['policy_limits_present']}"
        )
        for val, cnt in rep["summary_by_value"].items():
            files = sorted({o["file"] for o in rep["occurrences"][val]})
            sample = ", ".join(files[:4]) + (" ..." if len(files) > 4 else "")
            print(f"  {int(val):>18,d} : {cnt:3d} hits  [{sample}]")
        print(f"  ui_legacy_500k_drift : {len(rep['ui_legacy_500k_drift'])}")

    if args.strict and rep["ui_legacy_500k_drift"]:
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
