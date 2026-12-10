#!/usr/bin/env python3
"""
FrontierDoc — Shared Laplace Gates Runner (for Zed, Hermes, Archimedes, Oma).

Runs all registered Laplace `--self-test` gates under `python3 -O` either:
  - against a merged repository (`--repo-root .`), with CLEAN_WORKTREE_GUARD
    enabled under `--require-all` (fail-closed on dirty `git status --porcelain`;
    optional `--allow-dirty-tree` strictly for local development), or
  - directly against a folder of Laplace ZIP packages (`--zips-dir <dir>`),
    with MANDATORY SHA-256 verification (enabled by default, no opt-in flag)
    and `zip_safe_extract.safe_extract` before execution (closes ZIP-RUNNER).

Default registry: `contracts/gates_registry_v1.json` (migrated from legacy
`contracts/laplace_shared_gates_registry_v1.json`).

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import warnings
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from zip_safe_extract import SafeExtractError, safe_extract  # noqa: E402

DEFAULT_REGISTRY = Path(__file__).resolve().parent.parent / "contracts" / "gates_registry_v1.json"
HEX64_RE = re.compile(r"^[0-9a-f]{64}$")


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def _parse_sidecar_sha256(sidecar: Path) -> str | None:
    text = sidecar.read_text(encoding="utf-8").strip()
    if not text:
        return None
    token = text.splitlines()[0].strip().split()[0].lower()
    return token if HEX64_RE.match(token) else None


def _verify_zip_integrity(zp: Path, expected_sha256: str | None) -> tuple[bool, str]:
    """Fail-closed SHA-256 check enabled unconditionally for all --zips-dir runs."""
    target_sha: str | None = None
    if expected_sha256 is not None:
        cand = str(expected_sha256).strip().lower()
        if not HEX64_RE.match(cand):
            return False, f"ZIP_SHA256_INVALID_REGISTRY: {expected_sha256!r}"
        target_sha = cand
    else:
        sidecar = zp.with_name(zp.name + ".sha256")
        if not sidecar.is_file():
            return False, f"ZIP_SHA256_MISSING: no expected_sha256 or {sidecar.name}"
        parsed = _parse_sidecar_sha256(sidecar)
        if parsed is None:
            return False, f"ZIP_SHA256_INVALID_SIDECAR: {sidecar.name}"
        target_sha = parsed

    actual = _sha256_file(zp)
    if actual != target_sha:
        return False, f"ZIP_SHA256_MISMATCH: expected={target_sha} actual={actual}"
    return True, "ok"


def _check_clean_worktree(repo_root: Path) -> tuple[bool, str]:
    """CLEAN_WORKTREE_GUARD for `--repo-root --require-all` (fail-closed on dirty git tree)."""
    if not shutil.which("git"):
        return True, "no_git"
    inside = subprocess.run(
        ["git", "rev-parse", "--is-inside-work-tree"],
        cwd=str(repo_root),
        capture_output=True,
        text=True,
    )
    if inside.returncode != 0 or inside.stdout.strip().lower() != "true":
        return True, "not_git_worktree"
    st = subprocess.run(
        ["git", "status", "--porcelain"],
        cwd=str(repo_root),
        capture_output=True,
        text=True,
    )
    if st.returncode != 0:
        return False, f"RUNNER_DIRTY_WORKTREE: git status failed rc={st.returncode}"
    dirty = st.stdout.strip()
    if dirty:
        first_line = dirty.splitlines()[0]
        return False, f"RUNNER_DIRTY_WORKTREE: {first_line} (CLEAN_WORKTREE_GUARD)"
    return True, "clean"


def _safe_resolve_under(root: Path, rel: str) -> Path | None:
    if not rel or rel.startswith("/") or "\\" in rel:
        return None
    parts = Path(rel).parts
    if any(p in ("", ".", "..") for p in parts):
        return None
    resolved_root = root.resolve()
    cand = root.joinpath(*parts)
    if cand.is_symlink():
        return None
    resolved_cand = cand.resolve()
    if resolved_root not in resolved_cand.parents:
        return None
    if not resolved_cand.is_file():
        return None
    return resolved_cand


def _select_runner_gates(registry: dict) -> list[dict]:
    gates = registry.get("gates") or []
    if registry.get("schema_version") == "gates_registry_v1":
        return [g for g in gates if g.get("shared_runner") is True]
    return gates


def run_one_gate(
    script_path: Path, cwd: Path, expected_marker: str, extra_args: list[str] | None = None
) -> tuple[bool, str]:
    proc = subprocess.run(
        [sys.executable, "-O", str(script_path), "--self-test", *(extra_args or [])],
        cwd=str(cwd),
        capture_output=True,
        text=True,
    )
    lines = [ln.strip() for ln in proc.stdout.splitlines() if ln.strip()]
    tail = lines[-1] if lines else (proc.stderr.strip()[:160] or "<empty>")
    ok = (proc.returncode == 0) and (expected_marker in proc.stdout)
    return ok, tail


def run_suite(
    registry: dict,
    repo_root: Path | None,
    zips_dir: Path | None,
    require_all: bool,
    allow_dirty_tree: bool = False,
) -> tuple[int, dict]:
    gates = _select_runner_gates(registry)

    if repo_root is not None and require_all and not allow_dirty_tree:
        clean_ok, clean_detail = _check_clean_worktree(repo_root)
        if not clean_ok:
            summary = {
                "status": "FAIL",
                "error": clean_detail,
                "passed": 0,
                "failed": 1,
                "missing": 0,
                "total_registered": len(gates),
                "results": [{"gate_id": "CLEAN_WORKTREE_GUARD", "status": "FAIL", "detail": clean_detail}],
            }
            print(f"  [FAIL] CLEAN_WORKTREE_GUARD -> {clean_detail}")
            print(f"LAPLACE_SHARED_GATES_FAIL passed=0/{len(gates)} failed=1 missing=0")
            return 1, summary

    results = []
    passed = 0
    failed = 0
    missing = 0

    with tempfile.TemporaryDirectory(prefix="laplace_shared_gates_") as td:
        tmp = Path(td)
        unpacked_cache: dict[str, Path] = {}
        failed_zips: dict[str, str] = {}

        for g in gates:
            gid = g["gate_id"]
            rel = g["script"]
            marker = g["expected_marker"]
            zname = g.get("package_zip") or ""

            target_script: Path | None = None
            run_cwd: Path | None = None

            if zips_dir is not None:
                if not zname or "/" in zname or "\\" in zname or ".." in zname:
                    failed += 1
                    detail = f"ZIP_UNSAFE_ARCHIVE_NAME: {zname!r}"
                    results.append({"gate_id": gid, "status": "FAIL", "detail": detail})
                    print(f"  [FAIL] {gid} -> {detail}")
                    continue

                zp = zips_dir / zname
                if zp.is_file():
                    if zname in failed_zips:
                        failed += 1
                        detail = failed_zips[zname]
                        results.append({"gate_id": gid, "status": "FAIL", "detail": detail})
                        print(f"  [FAIL] {gid} -> {detail}")
                        continue

                    if zname not in unpacked_cache:
                        sha_ok, sha_detail = _verify_zip_integrity(
                            zp,
                            expected_sha256=g.get("expected_sha256"),
                        )
                        if not sha_ok:
                            failed_zips[zname] = sha_detail
                            failed += 1
                            results.append({"gate_id": gid, "status": "FAIL", "detail": sha_detail})
                            print(f"  [FAIL] {gid} -> {sha_detail}")
                            continue

                        dest = tmp / zname.removesuffix(".zip")
                        try:
                            safe_extract(zp, dest)
                        except (SafeExtractError, OSError, zipfile.BadZipFile) as exc:
                            detail = f"ZIP_SAFE_EXTRACT_FAIL: {exc}"
                            failed_zips[zname] = detail
                            failed += 1
                            results.append({"gate_id": gid, "status": "FAIL", "detail": detail})
                            print(f"  [FAIL] {gid} -> {detail}")
                            continue
                        unpacked_cache[zname] = dest

                    cand = _safe_resolve_under(unpacked_cache[zname], rel)
                    if cand is not None:
                        target_script = cand
                        run_cwd = unpacked_cache[zname]
            elif repo_root is not None:
                cand = _safe_resolve_under(repo_root, rel)
                if cand is not None:
                    target_script = cand
                    run_cwd = repo_root

            if target_script is None or run_cwd is None:
                missing += 1
                status = "MISSING_FAIL" if require_all else "SKIPPED_NOT_INSTALLED"
                if require_all:
                    failed += 1
                results.append({"gate_id": gid, "status": status, "detail": f"not found: {rel}"})
                print(f"  [{status}] {gid} ({rel})")
                continue

            ok, tail = run_one_gate(target_script, run_cwd, marker, g.get("self_test_extra_args"))
            if ok:
                passed += 1
                results.append({"gate_id": gid, "status": "PASS", "detail": tail})
                print(f"  [PASS] {gid} -> {tail}")
            else:
                failed += 1
                results.append({"gate_id": gid, "status": "FAIL", "detail": tail})
                print(f"  [FAIL] {gid} -> {tail}")

    summary = {
        "status": "PASS" if failed == 0 and (passed > 0 or not require_all) else "FAIL",
        "passed": passed,
        "failed": failed,
        "missing": missing,
        "total_registered": len(gates),
        "results": results,
    }
    if summary["status"] == "PASS":
        print(f"LAPLACE_SHARED_GATES_PASS passed={passed}/{len(gates)} failed=0 missing={missing}")
        return 0, summary
    print(f"LAPLACE_SHARED_GATES_FAIL passed={passed}/{len(gates)} failed={failed} missing={missing}")
    return 1, summary


def _make_zip(path: Path, entries: list[tuple[str, bytes, int | None]]) -> str:
    with warnings.catch_warnings():
        warnings.simplefilter("ignore", UserWarning)
        with zipfile.ZipFile(path, "w", compression=zipfile.ZIP_DEFLATED) as zf:
            for name, payload, mode in entries:
                info = zipfile.ZipInfo(name)
                if mode is not None:
                    info.external_attr = mode << 16
                zf.writestr(info, payload)
    return _sha256_file(path)


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="runner_selftest_") as td:
        root = Path(td)
        (root / "scripts").mkdir()
        (root / "scripts/good_gate.py").write_text(
            'import sys\nprint("MOCK_GOOD_PASS")\nsys.exit(0)\n', encoding="utf-8"
        )
        (root / "scripts/bad_gate.py").write_text(
            'import sys\nprint("MOCK_BAD_FAIL")\nsys.exit(1)\n', encoding="utf-8"
        )

        reg_good = {"gates": [{"gate_id": "g1", "script": "scripts/good_gate.py", "package_zip": "x.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        reg_bad = {"gates": [{"gate_id": "g2", "script": "scripts/bad_gate.py", "package_zip": "x.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        reg_miss = {"gates": [{"gate_id": "g3", "script": "scripts/no_such_gate.py", "package_zip": "x.zip", "expected_marker": "X"}]}

        rc1, _ = run_suite(reg_good, repo_root=root, zips_dir=None, require_all=True)
        rc2, _ = run_suite(reg_bad, repo_root=root, zips_dir=None, require_all=True)
        rc3, _ = run_suite(reg_miss, repo_root=root, zips_dir=None, require_all=True)

        # Negative controls for ZIP-RUNNER: zip-slip, symlink, bad SHA-256, missing SHA-256 (default ON).
        zips = root / "zips"
        zips.mkdir()
        canary = root / "rce_canary.txt"
        evil_payload = f'from pathlib import Path\nPath({str(canary)!r}).write_text("PWNED")\nprint("MOCK_GOOD_PASS")\n'.encode("utf-8")

        slip_zip = zips / "slip.zip"
        slip_sha = _make_zip(slip_zip, [("../escape.txt", b"pwn", None), ("scripts/g.py", evil_payload, None)])
        (zips / "slip.zip.sha256").write_text(f"{slip_sha}  slip.zip\n", encoding="utf-8")
        reg_slip = {"gates": [{"gate_id": "g4", "script": "scripts/g.py", "package_zip": "slip.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        rc4, sum4 = run_suite(reg_slip, repo_root=None, zips_dir=zips, require_all=True)
        t4_ok = (rc4 == 1) and (not canary.exists()) and ("ZIP_SAFE_EXTRACT_FAIL" in sum4["results"][0]["detail"])

        sym_zip = zips / "sym.zip"
        sym_sha = _make_zip(sym_zip, [("scripts/g.py", b"../../etc/passwd", 0o120777)])
        (zips / "sym.zip.sha256").write_text(f"{sym_sha}  sym.zip\n", encoding="utf-8")
        reg_sym = {"gates": [{"gate_id": "g5", "script": "scripts/g.py", "package_zip": "sym.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        rc5, sum5 = run_suite(reg_sym, repo_root=None, zips_dir=zips, require_all=True)
        t5_ok = (rc5 == 1) and ("ZIP_SAFE_EXTRACT_FAIL" in sum5["results"][0]["detail"])

        sha_zip = zips / "badsha.zip"
        _make_zip(sha_zip, [("scripts/g.py", evil_payload, None)])
        (zips / "badsha.zip.sha256").write_text("0" * 64 + "  badsha.zip\n", encoding="utf-8")
        reg_sha = {"gates": [{"gate_id": "g6", "script": "scripts/g.py", "package_zip": "badsha.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        rc6, sum6 = run_suite(reg_sha, repo_root=None, zips_dir=zips, require_all=True)
        t6_ok = (rc6 == 1) and (not canary.exists()) and ("ZIP_SHA256_MISMATCH" in sum6["results"][0]["detail"])

        nosha_zip = zips / "nosha.zip"
        _make_zip(nosha_zip, [("scripts/g.py", evil_payload, None)])
        reg_nosha = {"gates": [{"gate_id": "g7", "script": "scripts/g.py", "package_zip": "nosha.zip", "expected_marker": "MOCK_GOOD_PASS"}]}
        rc7, sum7 = run_suite(reg_nosha, repo_root=None, zips_dir=zips, require_all=True)
        t7_ok = (rc7 == 1) and (not canary.exists()) and ("ZIP_SHA256_MISSING" in sum7["results"][0]["detail"])

        # T8: CLEAN_WORKTREE_GUARD under --repo-root --require-all (and --allow-dirty-tree override).
        git_repo = root / "git_repo"
        (git_repo / "scripts").mkdir(parents=True)
        (git_repo / "scripts/good_gate.py").write_text(
            'import sys\nprint("MOCK_GOOD_PASS")\nsys.exit(0)\n', encoding="utf-8"
        )
        env = {
            **os.environ,
            "GIT_AUTHOR_NAME": "laplace",
            "GIT_AUTHOR_EMAIL": "laplace@example.invalid",
            "GIT_COMMITTER_NAME": "laplace",
            "GIT_COMMITTER_EMAIL": "laplace@example.invalid",
        }
        subprocess.run(["git", "init", "-q"], cwd=str(git_repo), check=True, env=env)
        subprocess.run(["git", "add", "."], cwd=str(git_repo), check=True, env=env)
        subprocess.run(["git", "commit", "-q", "-m", "clean"], cwd=str(git_repo), check=True, env=env)
        (git_repo / "DIRTY_UNTRACKED.tmp").write_text("dirty\n", encoding="utf-8")
        rc8_block, sum8 = run_suite(reg_good, repo_root=git_repo, zips_dir=None, require_all=True, allow_dirty_tree=False)
        rc8_allow, _ = run_suite(reg_good, repo_root=git_repo, zips_dir=None, require_all=True, allow_dirty_tree=True)
        t8_ok = (
            rc8_block == 1
            and "RUNNER_DIRTY_WORKTREE" in (sum8.get("error") or "")
            and rc8_allow == 0
        )

        checks = [
            ("T1_HEALTHY_GATE_PASS", rc1 == 0),
            ("T2_BROKEN_GATE_RED", rc2 == 1),
            ("T3_MISSING_REQUIRED_GATE_RED", rc3 == 1),
            ("T4_ZIP_SLIP_BLOCKED_RED", t4_ok),
            ("T5_ZIP_SYMLINK_BLOCKED_RED", t5_ok),
            ("T6_ZIP_BAD_SHA256_BLOCKED_RED", t6_ok),
            ("T7_ZIP_MISSING_SHA256_BLOCKED_RED", t7_ok),
            ("T8_REPO_DIRTY_WORKTREE_BLOCKED_RED", t8_ok),
        ]
        ok_cnt = sum(1 for _, ok in checks if ok)
        for name, ok in checks:
            print(f"  [{'OK' if ok else 'FAIL'}] {name}")
        if ok_cnt == len(checks):
            print(f"LAPLACE_SHARED_RUNNER_SELFTEST_PASS {ok_cnt}/{len(checks)}")
            return 0
        print(f"LAPLACE_SHARED_RUNNER_SELFTEST_FAIL {ok_cnt}/{len(checks)}")
        return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Run all registered Laplace `--self-test` gates")
    ap.add_argument("--self-test", action="store_true", help="Run runner's own 8/8 self-test")
    ap.add_argument("--registry", default=str(DEFAULT_REGISTRY), help="Path to contracts/gates_registry_v1.json")
    ap.add_argument("--repo-root", default=None, help="Merged repository root containing scripts/verify_*.py")
    ap.add_argument("--zips-dir", default=None, help="Directory containing canonical Laplace ZIP packages (SHA-256 mandatory)")
    ap.add_argument("--require-all", action="store_true", help="Fail closed if any registered gate is missing (also enforces CLEAN_WORKTREE_GUARD)")
    ap.add_argument("--allow-dirty-tree", action="store_true", help="Local-dev only: bypass CLEAN_WORKTREE_GUARD for --repo-root --require-all")
    ap.add_argument("--json-out", default=None, help="Optional JSON report output path")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    reg = json.loads(Path(args.registry).read_text(encoding="utf-8"))
    repo_root = Path(args.repo_root).resolve() if args.repo_root else (Path(".").resolve() if not args.zips_dir else None)
    zips_dir = Path(args.zips_dir).resolve() if args.zips_dir else None
    rc, summary = run_suite(
        reg,
        repo_root=repo_root,
        zips_dir=zips_dir,
        require_all=args.require_all,
        allow_dirty_tree=args.allow_dirty_tree,
    )
    if args.json_out:
        Path(args.json_out).write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return rc


if __name__ == "__main__":
    sys.exit(main())
