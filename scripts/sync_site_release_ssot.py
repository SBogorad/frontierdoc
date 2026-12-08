#!/usr/bin/env python3
"""
FrontierDoc v66.6.0 — Single-Source-of-Truth (SSOT) sync helper for `site/_data/release.yml`.

Eliminates manual double-editing of version numbers in Jekyll `site/index.md` and `site/releases.md`
(Oma Report #881, Recommendation #2). Zero external dependencies. Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import re
import sys
import tempfile
from pathlib import Path


def render_release_yml(version: str) -> str:
    return (
        "# Auto-generated from VERSION by scripts/sync_site_release_ssot.py. Do not edit manually.\n"
        f"version: \"{version}\"\n"
        f"tag: \"v{version}\"\n"
        f"branch: \"release/v{version}\"\n"
    )


def sync_or_check(repo_root: Path, write: bool) -> tuple[bool, str]:
    vpath = repo_root / "VERSION"
    if not vpath.exists():
        return False, "VERSION_FILE_MISSING"
    version = vpath.read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        return False, f"VERSION_INVALID_SEMVER:{version}"

    target = repo_root / "site" / "_data" / "release.yml"
    expected = render_release_yml(version)
    if write:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(expected, encoding="utf-8")
        return True, f"SYNCED:{target.relative_to(repo_root)}:{version}"

    if not target.exists():
        return False, f"SSOT_MISSING:{target.relative_to(repo_root)}"
    actual = target.read_text(encoding="utf-8")
    if actual != expected:
        return False, f"SSOT_DRIFT:{target.relative_to(repo_root)}"
    return True, f"SSOT_MATCH:{version}"


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="ssot_selftest_") as td:
        root = Path(td)
        (root / "VERSION").write_text("66.6.0\n", encoding="utf-8")
        # 1. Missing -> FAIL
        ok1, msg1 = sync_or_check(root, write=False)
        # 2. Write -> PASS, then check -> PASS
        ok2, msg2 = sync_or_check(root, write=True)
        ok3, msg3 = sync_or_check(root, write=False)
        # 3. Drift -> FAIL
        (root / "VERSION").write_text("66.6.1\n", encoding="utf-8")
        ok4, msg4 = sync_or_check(root, write=False)

        checks = [
            ("T1_MISSING_RED", (not ok1) and "SSOT_MISSING" in msg1, msg1),
            ("T2_WRITE_AND_CHECK_GREEN", ok2 and ok3, f"{msg2} | {msg3}"),
            ("T3_VERSION_BUMP_DRIFT_RED", (not ok4) and "SSOT_DRIFT" in msg4, msg4),
        ]
        for name, passed, detail in checks:
            print(f"  [{'OK' if passed else 'FAIL'}] {name} -> {detail}")
        if all(p for _, p, _ in checks):
            print("V66_6_0_SITE_SSOT_SELFTEST_PASS 3/3")
            return 0
        print("V66_6_0_SITE_SSOT_SELFTEST_FAIL")
        return 1


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync or check site/_data/release.yml from VERSION")
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--repo-root", default=".")
    parser.add_argument("--write", action="store_true", help="Write site/_data/release.yml from VERSION")
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    ok, msg = sync_or_check(Path(args.repo_root).resolve(), write=args.write)
    print(f"{'V66_6_0_SITE_SSOT_PASS' if ok else 'V66_6_0_SITE_SSOT_FAIL'} {msg}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
