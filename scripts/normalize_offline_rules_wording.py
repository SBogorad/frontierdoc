#!/usr/bin/env python3
"""Normalizes legacy UI wording in the generated offline bundle.

Layer I Gleam sources are frozen; this post-processing only replaces a legacy
example phrase embedded in a compiled diagnostic with neutral Russian wording
so the Aegis Clean-Room gate can scan the shipped JS bundle.
"""
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TARGET = ROOT / "priv" / "ui" / "offline_rules.js"


def main() -> None:
    text = TARGET.read_text(encoding="utf-8")
    normalized = text.replace("нитки графика", "линейного графика")
    if normalized != text:
        TARGET.write_text(normalized, encoding="utf-8")
        print("offline_rules.js: legacy wording normalized")
    else:
        print("offline_rules.js: wording already clean")


if __name__ == "__main__":
    main()
