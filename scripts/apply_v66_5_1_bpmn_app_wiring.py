#!/usr/bin/env python3
"""
FrontierDoc v66.5.1 — Idempotent wiring patcher for historical_bpmn_canvas_v66_5.js
and reverse Service Worker PRECACHE parity.

1. Inserts <script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script>
   immediately after tabel_cabinet_v64_3.js in priv/ui/app.html and syncs APK HTML copies.
2. Ensures every /app/static/*.js loaded via <script> in priv/ui/app.html (including
   docgraph_bridge.js, s01_context_bridge.js, historical_bpmn_canvas_v66_5.js) is listed
   in const PRECACHE = [...] inside priv/ui/sw.js and syncs deploy/mobile/public/app/static/sw.js.

Usage:
  python3 scripts/apply_v66_5_1_bpmn_app_wiring.py --repo-root .
"""
from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import sys

HTML_ANCHOR = '  <script src="/app/static/tabel_cabinet_v64_3.js" defer></script>\n'
HTML_SCRIPT_LINE = '  <script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script>\n'
HTML_TARGETS = (
    "priv/ui/app.html",
    "deploy/mobile/public/app/index.html",
    "deploy/mobile/public/index.html",
)
SW_TARGETS = (
    "priv/ui/sw.js",
    "deploy/mobile/public/app/static/sw.js",
)
APP_SCRIPT_RE = re.compile(r'<script\b[^>]*\bsrc=["\'](/app/static/[^"\']+\.js)["\']', re.IGNORECASE)
PRECACHE_RE = re.compile(r'(const\s+PRECACHE\s*=\s*\[)([\s\S]*?)(\];)')


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def patch_html(text: str) -> tuple[str, bool]:
    if "historical_bpmn_canvas_v66_5.js" in text:
        return text, False
    if HTML_ANCHOR not in text:
        raise ValueError("ANCHOR_NOT_FOUND: tabel_cabinet_v64_3.js <script> tag missing")
    return text.replace(HTML_ANCHOR, HTML_ANCHOR + HTML_SCRIPT_LINE, 1), True


def patch_sw_precache(sw_text: str, app_html_text: str) -> tuple[str, list[str]]:
    m = PRECACHE_RE.search(sw_text)
    if not m:
        raise ValueError("PRECACHE_ARRAY_NOT_FOUND in priv/ui/sw.js")
    body = m.group(2)
    existing = set(re.findall(r'["\']([^"\']+)["\']', body))
    app_scripts = sorted(set(APP_SCRIPT_RE.findall(app_html_text)))
    missing = [s for s in app_scripts if s not in existing]
    if not missing:
        return sw_text, []
    add_lines = "".join(f'  "{item}",\n' for item in missing)
    if not body.endswith("\n"):
        body = body + "\n"
    new_block = m.group(1) + body + add_lines + m.group(3)
    return sw_text[: m.start()] + new_block + sw_text[m.end() :], missing


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Wire historical_bpmn_canvas_v66_5.js into app.html, sw.js PRECACHE & APK mirrors"
    )
    parser.add_argument("--repo-root", default=".", help="Repository root (default: .)")
    args = parser.parse_args()

    repo_root = pathlib.Path(args.repo_root).resolve()
    app_html_path = repo_root / "priv/ui/app.html"
    sw_js_path = repo_root / "priv/ui/sw.js"
    if not app_html_path.is_file():
        print(f"MISSING_FILE: {app_html_path}", file=sys.stderr)
        return 1
    if not sw_js_path.is_file():
        print(f"MISSING_FILE: {sw_js_path}", file=sys.stderr)
        return 1

    updated_html, html_changed = patch_html(app_html_path.read_text(encoding="utf-8"))
    app_bytes = updated_html.encode("utf-8")

    html_synced = 0
    for rel in HTML_TARGETS:
        p = repo_root / rel
        if not p.is_file():
            if rel == "priv/ui/app.html":
                return 1
            continue
        if p.read_bytes() != app_bytes:
            p.write_bytes(app_bytes)
            html_synced += 1

    updated_sw, sw_added = patch_sw_precache(sw_js_path.read_text(encoding="utf-8"), updated_html)
    sw_bytes = updated_sw.encode("utf-8")

    sw_synced = 0
    for rel in SW_TARGETS:
        p = repo_root / rel
        if not p.is_file():
            if rel == "priv/ui/sw.js":
                return 1
            continue
        if p.read_bytes() != sw_bytes:
            p.write_bytes(sw_bytes)
            sw_synced += 1

    print(
        f"V66_5_1_BPMN_APP_WIRING_APPLIED html_changed={html_changed} html_synced={html_synced} "
        f"sw_added={len(sw_added)} sw_synced={sw_synced} "
        f"app_html_sha256={sha256_bytes(app_bytes)} sw_js_sha256={sha256_bytes(sw_bytes)}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
