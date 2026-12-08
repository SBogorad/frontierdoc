#!/usr/bin/env python3
"""FrontierDoc v0.1.0 — идемпотентный патчер подключения панели «Написать / Входящие».

Подключает messaging_panel_v0_1_0.js:
  1. priv/ui/app.html (Lustre/APK shell) + зеркала deploy/mobile/public/...;
  2. priv/ui/index.html (реальная страница /app по router.ex:ui_index_path/0);
  3. PRECACHE в priv/ui/sw.js + зеркало deploy/mobile/public/app/static/sw.js.

Повторный запуск ничего не меняет (changed=False). Якоря обязательны:
если s01_context_bridge.js отсутствует, патчер падает, а не «тихо добавляет куда-то».

Usage:
  python3 scripts/apply_v0_1_0_messaging_panel_wiring.py --repo-root .
"""
from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import sys

PANEL = "messaging_panel_v0_1_0.js"
PANEL_URL = "/app/static/" + PANEL
ANCHOR = '  <script src="/app/static/s01_context_bridge.js"'
SCRIPT_LINE = '  <script src="' + PANEL_URL + '" defer></script>\n'
HTML_TARGETS = (
    "priv/ui/app.html",
    "priv/ui/index.html",
    "deploy/mobile/public/app/index.html",
    "deploy/mobile/public/index.html",
)
SW_TARGETS = (
    "priv/ui/sw.js",
    "deploy/mobile/public/app/static/sw.js",
)
PRECACHE_RE = re.compile(r'(const\s+PRECACHE\s*=\s*\[)([\s\S]*?)(\];)')


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def patch_html(text: str, rel: str) -> tuple[str, bool]:
    if PANEL in text:
        return text, False
    if ANCHOR not in text:
        raise ValueError(f"ANCHOR_NOT_FOUND[{rel}]: s01_context_bridge.js <script> tag missing")
    lines = text.splitlines(keepends=True)
    for i, line in enumerate(lines):
        if ANCHOR in line:
            lines.insert(i + 1, SCRIPT_LINE)
            return "".join(lines), True
    raise ValueError(f"ANCHOR_LINE_NOT_FOUND[{rel}]")


def patch_sw(text: str) -> tuple[str, bool]:
    if PANEL_URL in text:
        return text, False
    m = PRECACHE_RE.search(text)
    if not m:
        raise ValueError("PRECACHE_ARRAY_NOT_FOUND in sw.js")
    body = m.group(2)
    if not body.endswith("\n"):
        body += "\n"
    body += f'  "{PANEL_URL}",\n'
    new = text[: m.start()] + m.group(1) + body + m.group(3) + text[m.end() :]
    return new, True


def main() -> int:
    ap = argparse.ArgumentParser(description="Wire messaging panel into /app, APK shells and SW PRECACHE")
    ap.add_argument("--repo-root", default=".")
    args = ap.parse_args()
    root = pathlib.Path(args.repo_root).resolve()

    sources: dict[str, bytes] = {}
    # app.html — каноничный источник для оболочки и APK-зеркал.
    app = root / "priv/ui/app.html"
    if not app.is_file():
        print(f"MISSING_FILE: {app}", file=sys.stderr)
        return 1
    app_text, app_changed = patch_html(app.read_text(encoding="utf-8"), "priv/ui/app.html")
    app_bytes = app_text.encode("utf-8")

    changed = 0
    for rel in HTML_TARGETS:
        p = root / rel
        if not p.is_file():
            print(f"MISSING_FILE: {p}", file=sys.stderr)
            return 1
        if rel == "priv/ui/app.html":
            new_bytes = app_bytes
        elif rel in ("deploy/mobile/public/app/index.html", "deploy/mobile/public/index.html"):
            new_bytes = app_bytes
        else:
            new_text, ch = patch_html(p.read_text(encoding="utf-8"), rel)
            new_bytes = new_text.encode("utf-8")
            changed += int(ch)
        if p.read_bytes() != new_bytes:
            p.write_bytes(new_bytes)
            changed += 1
        sources[rel] = new_bytes

    sw = root / "priv/ui/sw.js"
    if not sw.is_file():
        print(f"MISSING_FILE: {sw}", file=sys.stderr)
        return 1
    sw_text, sw_changed = patch_sw(sw.read_text(encoding="utf-8"))
    sw_bytes = sw_text.encode("utf-8")
    for rel in SW_TARGETS:
        p = root / rel
        if not p.is_file():
            print(f"MISSING_FILE: {p}", file=sys.stderr)
            return 1
        if p.read_bytes() != sw_bytes:
            p.write_bytes(sw_bytes)
            changed += 1
        sources[rel] = sw_bytes

    panel = root / "priv/ui" / PANEL
    if not panel.is_file():
        print(f"MISSING_FILE: {panel}", file=sys.stderr)
        return 1

    print(
        f"V0_1_0_MESSAGING_WIRING_APPLIED changed={changed} "
        f"app_changed={app_changed} sw_added={sw_changed} "
        f"app_html_sha256={sha256_bytes(app_bytes)} index_html_sha256={sha256_bytes(sources['priv/ui/index.html'])} "
        f"sw_js_sha256={sha256_bytes(sw_bytes)} panel_sha256={sha256_bytes(panel.read_bytes())}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
