#!/usr/bin/env python3
"""Копирует собранный Lustre UI + Zero-Server шим в WebView-ассеты Capacitor."""

from pathlib import Path
import shutil

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "priv" / "ui"
PUBLIC = ROOT / "deploy" / "mobile" / "public"
APP = PUBLIC / "app"
STATIC = APP / "static"

FILES = [
    "app.html",
    "app.css",
    "app.js",
    "sw.js",
    "manifest.webmanifest",
    "offline_rules.js",
    "offline_shim.js",
    "selftest.js",
    "offline_state.json",
]

def main() -> None:
    for directory in (STATIC, STATIC / "icons"):
        directory.mkdir(parents=True, exist_ok=True)
    html = (SRC / "app.html").read_text(encoding="utf-8")
    (PUBLIC / "index.html").write_text(html, encoding="utf-8")
    (APP / "index.html").write_text(html, encoding="utf-8")
    for name in FILES[1:]:
        source = SRC / name
        if not source.exists():
            raise SystemExit(f"нет ассета: {source}")
        shutil.copy2(source, STATIC / name)
    icons = SRC / "icons"
    if icons.exists():
        for icon in icons.iterdir():
            if icon.is_file():
                shutil.copy2(icon, STATIC / "icons" / icon.name)
    print(f"Zero-Server assets synchronized: {len(FILES)} files")

if __name__ == "__main__":
    main()
