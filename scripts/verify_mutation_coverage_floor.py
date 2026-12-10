#!/usr/bin/env python3
"""Mutation Coverage Floor & --require-erlang Fail-Closed Gate for verifier scripts (MIT)."""
from __future__ import annotations

import argparse
import ast
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

MUTATION_SIGNAL_RE = re.compile(
    r"--self-test|run_self_test|run_mutation|mutations_caught|neg_controls|negative_control|RED_OK|red_mutation",
    re.IGNORECASE,
)


def check_verifier_scripts(scripts_dir: Path, check_erlang_fail_closed: bool = True) -> dict[str, Any]:
    violations: list[dict[str, Any]] = []
    scripts = sorted(p for p in scripts_dir.glob("verify_*.py") if p.is_file())
    if not scripts:
        violations.append({"rule": "MC0_NO_VERIFIER_SCRIPTS", "dir": scripts_dir.as_posix()})

    checked = 0
    erlang_checked = 0
    for sp in scripts:
        checked += 1
        rel = sp.name
        txt = sp.read_text(encoding="utf-8")

        # Rule MC1: valid Python AST
        try:
            ast.parse(txt, filename=rel)
        except SyntaxError as exc:
            violations.append({"rule": "MC1_SYNTAX_ERROR", "script": rel, "detail": str(exc)})
            continue

        # Rule MC2: executable mutation / negative-control presence (strip comments)
        code_only = "\n".join(line.split("#", 1)[0] for line in txt.splitlines())
        if not MUTATION_SIGNAL_RE.search(code_only):
            violations.append({
                "rule": "MC2_MISSING_MUTATION_OR_NEGATIVE_CONTROL",
                "script": rel,
            })

        # Rule MC3: if --require-erlang is declared, running with empty PATH (no erl/gleam) MUST exit != 0
        if check_erlang_fail_closed and "--require-erlang" in code_only:
            erlang_checked += 1
            clean_env = dict(os.environ)
            clean_env["PATH"] = "/nonexistent_empty_path_for_fail_closed_check"
            res = subprocess.run(
                [sys.executable, "-O", str(sp), "--require-erlang"],
                env=clean_env,
                capture_output=True,
                text=True,
                timeout=20,
            )
            if res.returncode == 0:
                violations.append({
                    "rule": "MC3_REQUIRE_ERLANG_MASKED_EXIT_ZERO",
                    "script": rel,
                    "stdout": res.stdout.strip()[:160],
                })

    return {
        "ok": len(violations) == 0,
        "scripts_checked": checked,
        "require_erlang_checked": erlang_checked,
        "violations_count": len(violations),
        "violations": violations,
    }


def run_self_test() -> int:
    good_script = """#!/usr/bin/env python3
import argparse, shutil, sys
ap = argparse.ArgumentParser()
ap.add_argument("--self-test", action="store_true")
ap.add_argument("--require-erlang", action="store_true")
args = ap.parse_args()
if args.require_erlang and not shutil.which("erl"):
    sys.exit(1)
print("OK mutations_caught=1/1")
"""
    with tempfile.TemporaryDirectory(prefix="mutation_floor_st_") as td:
        sdir = Path(td)

        def write_only(content: str, name: str = "verify_sample.py") -> None:
            for p in sdir.glob("*.py"):
                p.unlink()
            (sdir / name).write_text(content, encoding="utf-8")

        # Baseline GREEN
        write_only(good_script)
        r0 = check_verifier_scripts(sdir)
        if not r0["ok"] or r0["require_erlang_checked"] != 1:
            print(f"SELF_TEST_BASELINE_FAILED: {r0}", file=sys.stderr)
            return 1

        mutations = [
            (
                "M1_missing_mutation_signal",
                lambda: write_only("import sys\nprint('always green')\nsys.exit(0)\n"),
                "MC2_MISSING_MUTATION_OR_NEGATIVE_CONTROL",
            ),
            (
                "M2_require_erlang_exit_zero",
                lambda: write_only(
                    "import argparse, sys\nap = argparse.ArgumentParser()\n"
                    "ap.add_argument('--require-erlang', action='store_true')\n"
                    "ap.parse_args()\nprint('RED_OK masked')\nsys.exit(0)\n"
                ),
                "MC3_REQUIRE_ERLANG_MASKED_EXIT_ZERO",
            ),
            (
                "M3_syntax_error",
                lambda: write_only("def broken(:\n    pass\n"),
                "MC1_SYNTAX_ERROR",
            ),
            (
                "M4_empty_scripts_dir",
                lambda: [p.unlink() for p in sdir.glob("*.py")],
                "MC0_NO_VERIFIER_SCRIPTS",
            ),
        ]

        for name, mut_fn, expected_rule in mutations:
            write_only(good_script)
            mut_fn()
            res = check_verifier_scripts(sdir)
            rules = {v["rule"] for v in res["violations"]}
            if res["ok"] or expected_rule not in rules:
                print(f"SELF_TEST_MUTATION_MISSED {name}: expected={expected_rule} got={res}", file=sys.stderr)
                return 1

    print("MUTATION_COVERAGE_FLOOR_SELF_TEST_PASS (baseline=GREEN, mutations=4/4 RED_OK)")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Verify mutation coverage floor and --require-erlang fail-closed discipline.")
    ap.add_argument("--scripts-dir", type=Path, default=Path("scripts"))
    ap.add_argument("--json", action="store_true", dest="as_json")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    res = check_verifier_scripts(args.scripts_dir.resolve())
    if args.as_json:
        print(json.dumps(res, ensure_ascii=False, indent=2))
    elif res["ok"]:
        print(
            f"MUTATION_COVERAGE_FLOOR_PASS scripts={res['scripts_checked']} "
            f"require_erlang_fail_closed={res['require_erlang_checked']} violations=0"
        )
    else:
        print(f"MUTATION_COVERAGE_FLOOR_FAIL violations={res['violations_count']}", file=sys.stderr)
        for v in res["violations"][:20]:
            print(f"  - {json.dumps(v, ensure_ascii=False)}", file=sys.stderr)
    return 0 if res["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
