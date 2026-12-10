#!/usr/bin/env python3
"""
FrontierDoc / УКЛАД — PR «Zero UI Debt» Cleanup Script (dev/v0.1.0, ADR-003, ADR-010)
Clean-Room MIT | Python 3 stdlib only | 0 edits in src/ | BUILD_APK=0.

Removes all legacy, historical-duplicate, and unused UI files from priv/ui/
(including legacy priv/ui/index.html with ROME-HQ and all 67 legacy/historical
files), leaving strictly:
  - 6 canonical Calm UI /app core files (tokens.css, app.html, app_core.js,
    s01_document_card_preview.js, s16_process_graph_panel.js, sw.js)
  - 4 PWA assets (manifest.webmanifest, icons/icon.svg, icons/icon-192.png,
    icons/icon-512.png)
while keeping priv/historical_1885/ completely intact and isolated.

Usage:
  python3 scripts/apply_zero_ui_debt_cleanup.py --repo-root . --dry-run
  python3 scripts/apply_zero_ui_debt_cleanup.py --repo-root . --apply
"""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

KEEP_ALLOWLIST = {
    # 6 canonical Calm UI /app core files
    "tokens.css",
    "app.html",
    "app_core.js",
    "s01_document_card_preview.js",
    "s16_process_graph_panel.js",
    "sw.js",
    # 4 PWA assets
    "manifest.webmanifest",
    "icons/icon.svg",
    "icons/icon-192.png",
    "icons/icon-512.png",
}

REQUIRED_CORE_FILES = {
    "tokens.css",
    "app.html",
    "app_core.js",
    "s01_document_card_preview.js",
    "s16_process_graph_panel.js",
    "sw.js",
}


def prune_empty_dirs(ui_dir: Path) -> list[str]:
    removed_dirs: list[str] = []
    for d in sorted((p for p in ui_dir.rglob("*") if p.is_dir()), key=lambda p: len(p.parts), reverse=True):
        if not any(d.iterdir()):
            d.rmdir()
            removed_dirs.append(d.relative_to(ui_dir).as_posix())
    return removed_dirs


def main() -> int:
    parser = argparse.ArgumentParser(description="Remove legacy UI debt from priv/ui/ (ADR-010)")
    parser.add_argument("--repo-root", default=".", help="Repository root directory")
    parser.add_argument("--apply", action="store_true", help="Actually delete legacy files (default: dry-run)")
    parser.add_argument("--dry-run", action="store_true", help="Report files to remove without deleting")
    args = parser.parse_args()

    root = Path(args.repo_root).resolve()
    ui_dir = root / "priv" / "ui"
    if not ui_dir.is_dir():
        print(f"ZERO_UI_DEBT_ERROR: priv/ui not found at {ui_dir}", file=sys.stderr)
        return 2

    all_files = sorted(p.relative_to(ui_dir).as_posix() for p in ui_dir.rglob("*") if p.is_file())
    missing_core = sorted(REQUIRED_CORE_FILES - set(all_files))
    if missing_core:
        print(f"ZERO_UI_DEBT_ERROR: missing required core files: {missing_core}", file=sys.stderr)
        return 2

    to_remove = [rel for rel in all_files if rel not in KEEP_ALLOWLIST]
    to_keep = [rel for rel in all_files if rel in KEEP_ALLOWLIST]

    removed_dirs: list[str] = []
    if args.apply and not args.dry_run:
        for rel in to_remove:
            target = ui_dir / rel
            if target.is_file():
                target.unlink()
        removed_dirs = prune_empty_dirs(ui_dir)

    hist_dir = root / "priv" / "historical_1885"
    hist_count = sum(1 for p in hist_dir.rglob("*") if p.is_file()) if hist_dir.is_dir() else 0

    report = {
        "status": "ZERO_UI_DEBT_APPLIED" if (args.apply and not args.dry_run) else "ZERO_UI_DEBT_DRY_RUN",
        "priv_ui_kept_count": len(to_keep),
        "priv_ui_removed_count": len(to_remove),
        "priv_ui_removed_dirs": removed_dirs,
        "priv_historical_1885_preserved_files": hist_count,
        "kept_files": to_keep,
        "removed_files": to_remove,
    }
    print(json.dumps(report, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
