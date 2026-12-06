#!/usr/bin/env python3
"""Proactive Anti-"False-Green" Gate for Lean 4 / Lake (FrontierDoc v66.4.0+).

Prevents two real defect classes uncovered in v66.4.0:
1. Silent false-green `lake build` when `lakefile.lean` lacks `@[default_target]` (empty `.lake/build/lib/`).
2. Orphaned `/-- ... -/` doc-comments immediately before `end` after theorem deletion (e.g. commit 23a8911).

Supports:
  --self-test      : Runs 3 RED->GREEN negative mutations in an isolated /tmp directory.
  --require-lake   : Fails closed if `lake` is not on PATH or if any declared `lean_lib` lacks a `.olean`.
"""
from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ORPHAN_DOC_BEFORE_END_RE = re.compile(r"/--(?:(?!--/).)*?-/[\s\n]*\bend\b", re.DOTALL)
LEAN_LIB_RE = re.compile(r"(?m)^\s*lean_lib\s+([A-Za-z0-9_]+)\b")
DEFAULT_TARGET_RE = re.compile(r"@\[default_target\]")


def find_lakefile(repo_root: Path) -> Path | None:
    for cand in (
        repo_root / "formal" / "lakefile.lean",
        repo_root / "lakefile.lean",
        repo_root / "formal" / "lakefile.toml",
        repo_root / "lakefile.toml",
    ):
        if cand.is_file():
            return cand
    return None


def check_orphaned_doc_comments(formal_dir: Path) -> list[str]:
    errors: list[str] = []
    if not formal_dir.is_dir():
        return errors
    for lean_file in sorted(formal_dir.rglob("*.lean")):
        if lean_file.name == "lakefile.lean":
            continue
        txt = lean_file.read_text(encoding="utf-8")
        if ORPHAN_DOC_BEFORE_END_RE.search(txt):
            errors.append(f"ORPHANED_DOC_COMMENT_BEFORE_END: {lean_file.relative_to(formal_dir.parent).as_posix()}")
    return errors


def check_lakefile_default_targets(lakefile: Path) -> tuple[list[str], list[str]]:
    txt = lakefile.read_text(encoding="utf-8")
    libs = LEAN_LIB_RE.findall(txt)
    errors: list[str] = []
    if not libs:
        errors.append(f"NO_LEAN_LIBS_DECLARED: {lakefile}")
    if not DEFAULT_TARGET_RE.search(txt):
        errors.append(
            f"MISSING_DEFAULT_TARGET: {lakefile} has 0 @[default_target] annotations "
            f"(bare `lake build` will silently build 0 of {len(libs)} libraries!)"
        )
    return libs, errors


def check_live_lake_build(lakefile: Path, libs: list[str], require_lake: bool) -> list[str]:
    lake_bin = shutil.which("lake")
    if not lake_bin:
        if require_lake:
            return ["LAKE_NOT_FOUND_FAIL_CLOSED"]
        print("[WARN] lake binary not on PATH; skipped live `lake build` (pass --require-lake in CI)")
        return []
    lake_dir = lakefile.parent
    errors: list[str] = []
    for lib in libs:
        proc = subprocess.run([lake_bin, "build", lib], cwd=str(lake_dir), capture_output=True, text=True)
        if proc.returncode != 0:
            errors.append(f"LAKE_BUILD_FAIL({lib}): {(proc.stderr or proc.stdout).strip()[:300]}")
            continue
        olean_hits = list((lake_dir / ".lake" / "build" / "lib").rglob(f"{lib}.olean"))
        if not olean_hits:
            errors.append(f"MISSING_OLEAN_AFTER_BUILD({lib}): .lake/build/lib has no {lib}.olean")
    return errors


def run_self_test() -> int:
    caught = 0
    with tempfile.TemporaryDirectory(prefix="lake_gate_selftest_") as td:
        root = Path(td)
        formal = root / "formal"
        formal.mkdir()

        # Mutation 1: lakefile.lean without @[default_target] -> must FAIL
        lf_bad = formal / "lakefile.lean"
        lf_bad.write_text("import Lake\nopen Lake DSL\npackage formal\nlean_lib Foo\n", encoding="utf-8")
        _, errs1 = check_lakefile_default_targets(lf_bad)
        assert any("MISSING_DEFAULT_TARGET" in e for e in errs1), f"M1 missed: {errs1}"
        caught += 1

        # Mutation 2: lakefile.lean WITH @[default_target] -> must PASS
        lf_bad.write_text("import Lake\nopen Lake DSL\npackage formal\n@[default_target]\nlean_lib Foo\n", encoding="utf-8")
        libs2, errs2 = check_lakefile_default_targets(lf_bad)
        assert libs2 == ["Foo"] and not errs2, f"M2 unexpected: {errs2}"

        # Mutation 3: Orphaned doc-comment before `end` -> must FAIL
        bad_lean = formal / "OrphanTest.lean"
        bad_lean.write_text("namespace X\n/-- Orphaned doc comment -/\nend X\n", encoding="utf-8")
        errs3 = check_orphaned_doc_comments(formal)
        assert any("ORPHANED_DOC_COMMENT_BEFORE_END" in e for e in errs3), f"M3 missed: {errs3}"
        caught += 1

        # Clean Lean file -> must PASS
        bad_lean.write_text("namespace X\n/-- Attached -/\ntheorem ok : True := trivial\nend X\n", encoding="utf-8")
        errs4 = check_orphaned_doc_comments(formal)
        assert not errs4, f"M4 unexpected: {errs4}"
        caught += 1

    print(f"LAKE_ALL_TARGETS_GATE_SELF_TEST_PASS mutations_caught={caught}/3")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true")
    ap.add_argument(
        "--require-lake",
        action="store_true",
        default=os.environ.get("CI", "").lower() in ("1", "true", "yes")
        or os.environ.get("REQUIRE_LAKE", "").lower() in ("1", "true", "yes"),
    )
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    repo_root = Path(__file__).resolve().parent.parent
    errors: list[str] = []
    errors.extend(check_orphaned_doc_comments(repo_root / "formal"))

    lakefile = find_lakefile(repo_root)
    libs: list[str] = []
    if lakefile is None:
        print("[INFO] standalone mode: no lakefile.lean found; orphaned-doc check only")
    else:
        libs, lf_errs = check_lakefile_default_targets(lakefile)
        errors.extend(lf_errs)
        errors.extend(check_live_lake_build(lakefile, libs, require_lake=args.require_lake))

    if errors:
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        return 1

    print(f"LAKE_ALL_TARGETS_NOT_EMPTY_PASS libs={len(libs)} orphaned_docs=0")
    return 0


if __name__ == "__main__":
    sys.exit(main())
