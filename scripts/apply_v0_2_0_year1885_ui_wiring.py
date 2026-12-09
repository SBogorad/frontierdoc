#!/usr/bin/env python3
"""Idempotent wiring for FrontierDoc v0.2.0 Imperial Year 1885 UI panel (v1.1).
Wires <script src="/app/static/imperial_year_1885_panel_v0_2.js" defer></script>
into priv/ui/app.html and adds it to priv/ui/sw.js PRECACHE. 0 edits in src/.
"""

import argparse
from pathlib import Path

SCRIPT_TAG = '<script src="/app/static/imperial_year_1885_panel_v0_2.js" defer></script>'
SW_ASSET = '/app/static/imperial_year_1885_panel_v0_2.js'


def wire_app_html(app_html: Path) -> bool:
    if not app_html.exists():
        raise FileNotFoundError(f"Missing {app_html}")
    text = app_html.read_text(encoding="utf-8")
    if SW_ASSET in text:
        return False
    if "</body>" in text:
        updated = text.replace("</body>", f"  {SCRIPT_TAG}\n</body>", 1)
    else:
        updated = text + f"\n{SCRIPT_TAG}\n"
    app_html.write_text(updated, encoding="utf-8")
    return True


def wire_sw_js(sw_js: Path) -> bool:
    if not sw_js.exists():
        raise FileNotFoundError(f"Missing {sw_js}")
    text = sw_js.read_text(encoding="utf-8")
    if SW_ASSET in text:
        return False
    marker = "PRECACHE"
    idx = text.find(marker)
    if idx == -1:
        raise ValueError("PRECACHE array not found in sw.js")
    bracket = text.find("]", idx)
    if bracket == -1:
        raise ValueError("Closing bracket for PRECACHE not found in sw.js")
    insertion = f",\n  '{SW_ASSET}'"
    updated = text[:bracket].rstrip() + insertion + "\n" + text[bracket:]
    sw_js.write_text(updated, encoding="utf-8")
    return True


def main() -> int:
    parser = argparse.ArgumentParser(description="Wire v0.2.0 Imperial Year 1885 UI panel (v1.1).")
    parser.add_argument("--repo-root", default=".", help="Repository root path")
    args = parser.parse_args()
    root = Path(args.repo_root).resolve()

    c1 = wire_app_html(root / "priv/ui/app.html")
    c2 = wire_sw_js(root / "priv/ui/sw.js")
    print(f"v0_2_0_year1885_ui_wiring: OK (app_html_changed={c1}, sw_js_changed={c2})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
