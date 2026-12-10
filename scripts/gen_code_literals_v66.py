#!/usr/bin/env python3
"""Генератор read-only словаря кодов Слоя I и его инлайн в index.html (v66.0.0).

Источник истины — src/frontier_rules/frontiers/*.gleam (ADR-001, только чтение).

Пишет два артефакта:
1. priv/ui/code_literals_v66.js — отдельный файл (для APK/офлайн-контекста);
2. блок внутри priv/ui/index.html между маркерами
   /* BEGIN GENERATED FD_CODES */ … /* END GENERATED FD_CODES */.

Блок обязан побайтно совпадать с выводом генератора — это проверяет
`scripts/lint_ui_code_literals.py --strict` (правило (а)), а вне блока
запрещены кавычечные литералы кодов (правило (б)).
"""
from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FRONTIERS = ROOT / "src" / "frontier_rules" / "frontiers"
OUT_JS = ROOT / "priv" / "ui" / "code_literals_v66.js"
INDEX = ROOT / "priv" / "ui" / "app.html"  # ADR-010: legacy index.html retired
CODE_RE = re.compile(r'regulation_code:\s*"([A-Z0-9][A-Z0-9-]*)"')
BEGIN = "/* BEGIN GENERATED FD_CODES */"
END = "/* END GENERATED FD_CODES */"


def layer1_codes() -> list[str]:
    codes: set[str] = set()
    for path in sorted(FRONTIERS.glob("*.gleam")):
        for match in CODE_RE.finditer(path.read_text(encoding="utf-8")):
            codes.add(match.group(1))
    return sorted(codes)


def render_block(codes: list[str] | None = None) -> str:
    """Канонический текст словаря (без маркеров)."""
    codes = codes if codes is not None else layer1_codes()
    rows = "\n".join(f'    {c.replace("-", "_")}: "{c}",' for c in codes)
    return "var FD_CODES = {\n" + rows + "\n  };".replace("\n  };", "\n};")


def render_js_file(codes: list[str] | None = None) -> str:
    codes = codes if codes is not None else layer1_codes()
    return (
        "/* FrontierDoc v66.0.0 — сгенерированный read-only словарь кодов Слоя I.\n"
        " * Источник: src/frontier_rules/frontiers/*.gleam (ADR-001, только чтение).\n"
        " * НЕ редактировать вручную: генерируется scripts/gen_code_literals_v66.py. */\n"
        "(function (root) {\n"
        '  "use strict";\n'
        + render_block(codes)
        + "\n\n"
        '  if (typeof module !== "undefined" && module.exports) module.exports = FD_CODES;\n'
        "  if (root) root.FD_CODES = FD_CODES;\n"
        '})(typeof window !== "undefined" ? window : globalThis);\n'
    )


def main() -> int:
    codes = layer1_codes()
    if not codes:
        raise SystemExit("GEN_FAIL: нет ни одного regulation_code в Слое I")

    # Do not create new files under priv/ (out of scope in the slimmed repo).
    if OUT_JS.is_file():
        OUT_JS.write_text(render_js_file(codes), encoding="utf-8")

    # ADR-010: the active Calm UI (app.html) has no generated FD_CODES block;
    # lint_ui_code_literals.py explicitly permits GENERATED_BLOCK_ABSENT.
    # Only inject when markers are present (legacy/offline HTML).
    if not INDEX.is_file():
        print(f"GEN_OK codes={len(codes)} block_bytes={len(render_block(codes))} inline=SKIPPED(no {INDEX.relative_to(ROOT)})")
        return 0
    html = INDEX.read_text(encoding="utf-8")
    if BEGIN not in html or END not in html:
        print(f"GEN_OK codes={len(codes)} block_bytes={len(render_block(codes))} inline=SKIPPED(no markers)")
        return 0
    block = (
        "<script>\n"
        f"{BEGIN}\n"
        f"{render_block(codes)}\n"
        f"{END}\n"
        "</script>"
    )
    if BEGIN in html and END in html:
        start = html.index(BEGIN)
        end = html.index(END) + len(END)
        # заменяем только содержимое между внешними <script>…
        s_tag = html.rfind("<script>", 0, start)
        e_tag = html.index("</script>", end) + len("</script>")
        html = html[:s_tag] + block + html[e_tag:]
    else:
        anchor = '  <script src="/app/static/offline_rules.js"></script>'
        if anchor not in html:
            raise SystemExit("GEN_FAIL: не найден якорь подключения offline_rules.js в index.html")
        html = html.replace(anchor, "  " + block + "\n" + anchor, 1)

    INDEX.write_text(html, encoding="utf-8")
    print(f"GEN_OK codes={len(codes)} block_bytes={len(render_block(codes))}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())