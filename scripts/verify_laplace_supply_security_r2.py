#!/usr/bin/env python3
"""
FrontierDoc — Laplace Supply/Release Security Gate (r2.1).

Verifies closure of supply/release hardening on top of supply_security_r1:
  - CLEAN_WORKTREE_GUARD (`scripts/release_artifact_finalize.sh`): fail-closed
    exit 2 (`dirty_worktree`) when `git status --porcelain` is non-empty, ALWAYS
    including under `--force`.
  - SUPPLY-ATTEST (`scripts/release_artifact_finalize.sh`): unconditional fail-closed
    `verify_attestation.py` (no `--help` guard) + required parent SHA-256 in release profile.
  - ZIP-RUNNER + CLEAN_WORKTREE_GUARD (`scripts/run_all_laplace_gates.py`): zero bare
    `.extractall(`, mandatory `zip_safe_extract.safe_extract`, mandatory default-ON SHA-256
    for `--zips-dir`, `CLEAN_WORKTREE_GUARD` under `--repo-root --require-all` with
    `--allow-dirty-tree` local-dev override, and 8/8 self-test under `python3 -O`.

`--self-test` enforces 8/8 negative controls in isolated `/tmp` with
`mutation_applied_check` and exact exit codes + error tokens.

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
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

DEFAULT_ROOT = Path(__file__).resolve().parent.parent


def check_repo(repo_root: Path, run_runner_selftest: bool = True) -> tuple[int, list[str]]:
    errors: list[str] = []

    fin_path = repo_root / "scripts" / "release_artifact_finalize.sh"
    run_path = repo_root / "scripts" / "run_all_laplace_gates.py"

    if not fin_path.is_file():
        errors.append("SUPPLY_ATTEST_FILE_MISSING: scripts/release_artifact_finalize.sh")
    else:
        fin_src = fin_path.read_text(encoding="utf-8")
        proc = subprocess.run(["bash", "-n", str(fin_path)], capture_output=True, text=True)
        if proc.returncode != 0:
            errors.append(f"SUPPLY_ATTEST_BASH_SYNTAX_FAIL: {proc.stderr.strip()}")
        if re.search(r"if\s+python3[^\n]*build_attestation\.py[^\n]*--help", fin_src):
            errors.append("SUPPLY_ATTEST_CONDITIONAL_HELP_FORBIDDEN: attestation gated on --help")
        if not re.search(r"(?m)^python3(?:\s+-O)?\s+scripts/verify_attestation\.py\b", fin_src):
            errors.append("SUPPLY_ATTEST_VERIFY_MISSING: unconditional verify_attestation.py not found")
        if "--zip" not in fin_src or "verify_attestation.py --zip" not in fin_src:
            errors.append("SUPPLY_ATTEST_ZIP_VERIFY_MISSING: verify_attestation.py --zip not found")
        if "parent_sha256_required_in_release_profile" not in fin_src or "--expected-parent-sha256" not in fin_src:
            errors.append("SUPPLY_ATTEST_PARENT_GUARD_MISSING: release parent SHA-256 guard not found")
        if "git status --porcelain" not in fin_src or "dirty_worktree" not in fin_src:
            errors.append("CLEAN_WORKTREE_GUARD_MISSING: git status --porcelain fail-closed guard not found")

    if not run_path.is_file():
        errors.append("ZIP_RUNNER_FILE_MISSING: scripts/run_all_laplace_gates.py")
    else:
        run_src = run_path.read_text(encoding="utf-8")
        if ".extractall(" in run_src:
            errors.append("ZIP_RUNNER_BARE_EXTRACTALL_FORBIDDEN: bare .extractall( found")
        if "from zip_safe_extract import" not in run_src or "safe_extract(" not in run_src:
            errors.append("ZIP_RUNNER_SAFE_EXTRACT_MISSING: zip_safe_extract.safe_extract not used")
        if "_verify_zip_integrity" not in run_src or "ZIP_SHA256_MISSING" not in run_src or "ZIP_SHA256_MISMATCH" not in run_src:
            errors.append("ZIP_RUNNER_SHA256_CHECK_MISSING: mandatory SHA-256 verification missing")
        if "--require-sha256" in run_src or "require_sha256: bool = False" in run_src:
            errors.append("ZIP_RUNNER_SHA256_MUST_BE_DEFAULT_ON: optional --require-sha256 flag must not gate SHA-256 check")
        if "RUNNER_DIRTY_WORKTREE" not in run_src or "--allow-dirty-tree" not in run_src:
            errors.append("RUNNER_CLEAN_WORKTREE_GUARD_MISSING: run_all_laplace_gates.py missing CLEAN_WORKTREE_GUARD")

        if run_runner_selftest and not errors:
            proc = subprocess.run(
                [sys.executable, "-O", str(run_path), "--self-test"],
                cwd=str(repo_root),
                capture_output=True,
                text=True,
            )
            if proc.returncode != 0 or "LAPLACE_SHARED_RUNNER_SELFTEST_PASS 8/8" not in proc.stdout:
                errors.append(
                    f"ZIP_RUNNER_SELFTEST_FAIL: rc={proc.returncode} tail={(proc.stdout + proc.stderr).strip()[-160:]}"
                )

    return (0 if not errors else 1), errors


def _run_mutation(
    base_root: Path,
    rel_file: str,
    mutate_fn,
    expected_token: str,
    label: str,
) -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix=f"mut_{label}_") as td:
        work = Path(td)
        (work / "scripts").mkdir(parents=True, exist_ok=True)
        for fname in ("release_artifact_finalize.sh", "run_all_laplace_gates.py"):
            shutil.copy2(base_root / "scripts" / fname, work / "scripts" / fname)
        target = work / rel_file
        before = target.read_text(encoding="utf-8")
        after = mutate_fn(before)
        if after == before:
            return False, f"MUTATION_NOT_APPLIED: {label}"
        target.write_text(after, encoding="utf-8")
        rc, errs = check_repo(work, run_runner_selftest=False)
        joined = " | ".join(errs)
        ok = (rc == 1) and (expected_token in joined)
        return ok, f"rc={rc} errs={joined or '<none>'}"


def _setup_mock_git_repo(work: Path, base_root: Path) -> None:
    sdir = work / "scripts"
    sdir.mkdir(parents=True, exist_ok=True)
    shutil.copy2(base_root / "scripts" / "release_artifact_finalize.sh", sdir / "release_artifact_finalize.sh")
    (work / "VERSION").write_text("0.1.0\n", encoding="utf-8")
    (sdir / "verify_release_version.py").write_text("import sys; sys.exit(0)\n", encoding="utf-8")
    (sdir / "verify_sidecars.py").write_text("import sys; sys.exit(0)\n", encoding="utf-8")
    (sdir / "build_attestation.py").write_text("import sys; sys.exit(1)\n", encoding="utf-8")
    (sdir / "verify_attestation.py").write_text(
        'import sys; print("ATTESTATION_FAIL: simulated_bad_sig", file=sys.stderr); sys.exit(2)\n',
        encoding="utf-8",
    )
    env = {
        **os.environ,
        "GIT_AUTHOR_NAME": "laplace",
        "GIT_AUTHOR_EMAIL": "laplace@example.invalid",
        "GIT_COMMITTER_NAME": "laplace",
        "GIT_COMMITTER_EMAIL": "laplace@example.invalid",
    }
    subprocess.run(["git", "init", "-q"], cwd=str(work), check=True, env=env)
    subprocess.run(["git", "add", "."], cwd=str(work), check=True, env=env)
    subprocess.run(["git", "commit", "-q", "-m", "baseline"], cwd=str(work), check=True, env=env)


def _run_live_finalize_fail_closed_test(base_root: Path) -> tuple[bool, str]:
    with tempfile.TemporaryDirectory(prefix="mut_M6_live_finalize_") as td:
        work = Path(td)
        _setup_mock_git_repo(work, base_root)
        proc = subprocess.run(
            ["bash", str(work / "scripts" / "release_artifact_finalize.sh")],
            cwd=str(work),
            capture_output=True,
            text=True,
        )
        ok = (proc.returncode == 2) and ("ATTESTATION_FAIL: simulated_bad_sig" in proc.stderr)
        return ok, f"rc={proc.returncode} stderr={proc.stderr.strip()}"


def _run_live_dirty_worktree_force_test(base_root: Path) -> tuple[bool, str]:
    """Proves CLEAN_WORKTREE_GUARD fails closed even when `--force` is passed."""
    with tempfile.TemporaryDirectory(prefix="mut_M7_dirty_tree_") as td:
        work = Path(td)
        _setup_mock_git_repo(work, base_root)
        (work / "UNTRACKED_DIRTY.tmp").write_text("dirty\n", encoding="utf-8")
        proc = subprocess.run(
            ["bash", str(work / "scripts" / "release_artifact_finalize.sh"), "--force"],
            cwd=str(work),
            capture_output=True,
            text=True,
        )
        ok = (
            proc.returncode == 2
            and "RELEASE_FINALIZE_FAIL: dirty_worktree" in proc.stderr
            and "[0/4]" not in proc.stdout
        )
        return ok, f"rc={proc.returncode} stderr={proc.stderr.strip().splitlines()[0] if proc.stderr.strip() else '<empty>'}"


def run_self_test(base_root: Path) -> int:
    base_rc, base_errs = check_repo(base_root, run_runner_selftest=False)
    if base_rc != 0:
        print(f"LAPLACE_SUPPLY_SECURITY_R2_SELFTEST_FAIL baseline_errors={base_errs}")
        return 1

    cases = [
        (
            "M1_SUPPLY_ATTEST_HELP_GUARD_REINTRODUCED",
            "scripts/release_artifact_finalize.sh",
            lambda s: s.replace(
                'python3 -O scripts/verify_attestation.py "${VERIFY_ATT_ARGS[@]}"',
                'if python3 scripts/build_attestation.py --help >/dev/null 2>&1; then\n  python3 -O scripts/verify_attestation.py "${VERIFY_ATT_ARGS[@]}"\nfi',
                1,
            ),
            "SUPPLY_ATTEST_CONDITIONAL_HELP_FORBIDDEN",
        ),
        (
            "M2_SUPPLY_ATTEST_MISSING_UNCONDITIONAL_VERIFY",
            "scripts/release_artifact_finalize.sh",
            lambda s: re.sub(
                r'(?m)^python3(?:\s+-O)?\s+scripts/verify_attestation\.py[^\n]*$',
                "# removed",
                s,
            ),
            "SUPPLY_ATTEST_VERIFY_MISSING",
        ),
        (
            "M3_SUPPLY_ATTEST_MISSING_PARENT_SHA_GUARD",
            "scripts/release_artifact_finalize.sh",
            lambda s: s.replace("parent_sha256_required_in_release_profile", "ignored_parent"),
            "SUPPLY_ATTEST_PARENT_GUARD_MISSING",
        ),
        (
            "M4_CLEAN_WORKTREE_GUARD_REMOVED",
            "scripts/release_artifact_finalize.sh",
            lambda s: s.replace("git status --porcelain", "true").replace("dirty_worktree", "ignored"),
            "CLEAN_WORKTREE_GUARD_MISSING",
        ),
        (
            "M5_ZIP_RUNNER_BARE_EXTRACTALL_REINTRODUCED",
            "scripts/run_all_laplace_gates.py",
            lambda s: s.replace("safe_extract(zp, dest)", "zf.extractall(dest)", 1),
            "ZIP_RUNNER_BARE_EXTRACTALL_FORBIDDEN",
        ),
        (
            "M8_RUNNER_CLEAN_WORKTREE_GUARD_REMOVED",
            "scripts/run_all_laplace_gates.py",
            lambda s: s.replace("RUNNER_DIRTY_WORKTREE", "IGNORED_TREE"),
            "RUNNER_CLEAN_WORKTREE_GUARD_MISSING",
        ),
    ]

    passed = 0
    total = len(cases) + 2
    for label, rel, fn, token in cases:
        ok, detail = _run_mutation(base_root, rel, fn, token, label)
        print(f"  [{'RED_OK' if ok else 'MISS'}] {label} -> {detail}")
        if ok:
            passed += 1

    m6_ok, m6_detail = _run_live_finalize_fail_closed_test(base_root)
    print(f"  [{'RED_OK' if m6_ok else 'MISS'}] M6_RUNTIME_FINALIZE_BROKEN_VERIFY_FAIL_CLOSED -> {m6_detail}")
    if m6_ok:
        passed += 1

    m7_ok, m7_detail = _run_live_dirty_worktree_force_test(base_root)
    print(f"  [{'RED_OK' if m7_ok else 'MISS'}] M7_RUNTIME_FINALIZE_DIRTY_WORKTREE_WITH_FORCE_FAIL_CLOSED -> {m7_detail}")
    if m7_ok:
        passed += 1

    if passed == total:
        print(f"LAPLACE_SUPPLY_SECURITY_R2_SELFTEST_PASS {passed}/{total}")
        return 0
    print(f"LAPLACE_SUPPLY_SECURITY_R2_SELFTEST_FAIL {passed}/{total}")
    return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify Laplace supply/release security fixes r2.1 (8/8 negative controls)")
    ap.add_argument("--repo-root", default=str(DEFAULT_ROOT), help="Repository root to verify")
    ap.add_argument("--self-test", action="store_true", help="Run 8/8 negative-control self-test")
    args = ap.parse_args()

    root = Path(args.repo_root).resolve()
    if args.self_test:
        return run_self_test(root)

    rc, errs = check_repo(root, run_runner_selftest=True)
    if rc == 0:
        print("LAPLACE_SUPPLY_SECURITY_R2_PASS clean_worktree_guard=ok supply_attest=ok zip_runner_sha256_default=ok runner_selftest=8/8")
        return 0
    for e in errs:
        print(f"FAIL: {e}", file=sys.stderr)
    print(f"LAPLACE_SUPPLY_SECURITY_R2_FAIL errors={len(errs)}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
