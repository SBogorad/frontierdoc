#!/usr/bin/env python3
"""Генерирует read-only словарь кодов Слоя I для UI (v66.0.0, аудит №466–№469).

Источник истины — src/frontier_rules/frontiers/*.gleam (ADR-001, только чтение).
Выход: priv/ui/code_literals_v66.js (window.FD_CODES). Руками не править.
"""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FRONTIERS = ROOT / "src" / "frontier_rules" / "frontiers"
OUT = ROOT / "priv" / "ui" / "code_literals_v66.js"
CODE_RE = re.compile(r'regulation_code:\s*"([A-Z0-9][A-Z0-9-]*)"')


def main() -> int:
    codes = set()
    for path in sorted(FRONTIERS.glob("*.gleam")):
        for match in CODE_RE.finditer(path.read_text(encoding="utf-8")):
            codes.add(match.group(1))
    if not codes:
        raise SystemExit("GEN_FAIL: нет ни одного regulation_code в Слое I")
    lines = [
        "/* FrontierDoc v66.0.0 — сгенерированный read-only словарь кодов Слоя I.",
        " * Источник: src/frontier_rules/frontiers/*.gleam (ADR-001, только чтение).",
        " * НЕ редактировать вручную: генерируется scripts/gen_code_literals_v66.py.",
        " * Назначение: убрать рукописные литералы кодов из index.html. */",
        "(function (root) {",
        '  "use strict";',
        "  var FD_CODES = {",
    ]
    for code in sorted(codes):
        lines.append(f'    {code.replace("-", "_")}: "{code}",')
    lines += [
        "  };",
        "",
        '  if (typeof module !== "undefined" && module.exports) module.exports = FD_CODES;',
        "  if (root) root.FD_CODES = FD_CODES;",
        '})(typeof window !== "undefined" ? window : globalThis);',
        "",
    ]
    OUT.write_text("\n".join(lines), encoding="utf-8")
    print(f"GEN_OK {OUT.relative_to(ROOT)}: {len(codes)} кодов")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())