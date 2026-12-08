#!/usr/bin/env python3
"""
FrontierDoc — Shared Laplace Gates Runner (for Zed, Hermes, Archimedes, Aegis, Oma).

Runs all registered Laplace `--self-test` gates under `python3 -O` either:
  - against a merged repository (`--repo-root .`), or
  - directly against a folder of Laplace ZIP packages (`--zips-dir <dir>`).

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

DEFAULT_REGISTRY = Path(__file__).resolve().parent.parent / "contracts" / "laplace_shared_gates_registry_v1.json"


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
) -> tuple[int, dict]:
    gates = registry.get("gates") or []
    results = []
    passed = 0
    failed = 0
    missing = 0

    with tempfile.TemporaryDirectory(prefix="laplace_shared_gates_") as td:
        tmp = Path(td)
        unpacked_cache: dict[str, Path] = {}

        for g in gates:
            gid = g["gate_id"]
            rel = g["script"]
            marker = g["expected_marker"]
            zname = g["package_zip"]

            target_script: Path | None = None
            run_cwd: Path | None = None

            if zips_dir is not None:
                zp = zips_dir / zname
                if zp.is_file():
                    if zname not in unpacked_cache:
                        dest = tmp / zname.replace(".zip", "")
                        dest.mkdir(parents=True, exist_ok=True)
                        with zipfile.ZipFile(zp) as zf:
                            zf.extractall(dest)
                        unpacked_cache[zname] = dest
                    cand = unpacked_cache[zname] / rel
                    if cand.is_file():
                        target_script = cand
                        run_cwd = unpacked_cache[zname]
            elif repo_root is not None:
                cand = repo_root / rel
                if cand.is_file():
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

        checks = [
            ("T1_HEALTHY_GATE_PASS", rc1 == 0),
            ("T2_BROKEN_GATE_RED", rc2 == 1),
            ("T3_MISSING_REQUIRED_GATE_RED", rc3 == 1),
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
    ap.add_argument("--self-test", action="store_true", help="Run runner's own 3/3 self-test")
    ap.add_argument("--registry", default=str(DEFAULT_REGISTRY), help="Path to laplace_shared_gates_registry_v1.json")
    ap.add_argument("--repo-root", default=None, help="Merged repository root containing scripts/verify_*.py")
    ap.add_argument("--zips-dir", default=None, help="Directory containing canonical Laplace ZIP packages")
    ap.add_argument("--require-all", action="store_true", help="Fail closed if any registered gate is missing")
    ap.add_argument("--json-out", default=None, help="Optional JSON report output path")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    reg = json.loads(Path(args.registry).read_text(encoding="utf-8"))
    repo_root = Path(args.repo_root).resolve() if args.repo_root else (Path(".").resolve() if not args.zips_dir else None)
    zips_dir = Path(args.zips_dir).resolve() if args.zips_dir else None
    rc, summary = run_suite(reg, repo_root=repo_root, zips_dir=zips_dir, require_all=args.require_all)
    if args.json_out:
        Path(args.json_out).write_text(json.dumps(summary, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return rc


if __name__ == "__main__":
    sys.exit(main())
