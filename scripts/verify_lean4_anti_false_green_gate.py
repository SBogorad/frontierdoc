#!/usr/bin/env python3
"""Anti-False-Green Lean 4 Verification Gate for FrontierDoc (dev/v0.1.0, MIT).

Closes Aegis §2.3 & 14-contour receipt requirement for Synchron:
  L1. Zero `sorry` in non-comment Lean 4 code.
  L2. Zero `axiom` in non-comment Lean 4 code.
  L3. Zero `native_decide` in non-comment Lean 4 code.
  L4. Zero `admit` in non-comment Lean 4 code.
  L5. Zero `@[implemented_by` / `@[extern` proof bypasses.
  L6. Machine-counts `lean_lib` / `lean_exe` targets from `lakefile.lean`/`lakefile.toml`
      and `theorem`/`lemma` declarations across `formal/**/*.lean` (enforcing optional floors).
  L7. Executes real `lake build` when `--require-lake` is set (fail-closed rc=1 if `lake`
      is missing or build fails; never fakes green).
  L8. Emits machine-readable JSON (`--json`, `--receipt-out`) with deterministic `source_sha256`.

Stdlib only, `python3 -O` safe (no `assert` used for validation).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import stat
import subprocess
import sys
import tempfile
from pathlib import Path
from typing import Any

SCHEMA_VERSION = "lean4_anti_false_green_receipt_v1"

RE_FORBIDDEN = [
    ("L1_FORBIDDEN_SORRY", re.compile(r"\bsorry\b")),
    ("L2_FORBIDDEN_AXIOM", re.compile(r"\baxiom\b")),
    ("L3_FORBIDDEN_NATIVE_DECIDE", re.compile(r"\bnative_decide\b")),
    ("L4_FORBIDDEN_ADMIT", re.compile(r"\badmit\b")),
    ("L5_FORBIDDEN_EXTERN", re.compile(r"@\[\s*(?:implemented_by|extern)\b")),
]

RE_THEOREM_DECL = re.compile(r"(?m)^\s*(?:private\s+|protected\s+)?(?:theorem|lemma)\s+([A-Za-z_][A-Za-z0-9_']*)\b")
RE_LAKEFILE_LEAN_TARGET = re.compile(r"(?m)^\s*(?:lean_lib|lean_exe)\s+([A-Za-z_][A-Za-z0-9_'\.\"]*)\b")
RE_LAKEFILE_TOML_TARGET = re.compile(r'(?m)^\s*\[\[(?:lean_lib|lean_exe)\]\]\s*(?:\n(?:[^\[]*))?\bname\s*=\s*"([^"]+)"')


def strip_lean_comments(src: str) -> str:
    """Remove Lean 4 `--` line comments and nested `/- ... -/` block comments, preserving newlines."""
    out: list[str] = []
    i = 0
    n = len(src)
    depth = 0
    in_str = False
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if depth > 0:
            if ch == "/" and nxt == "-":
                depth += 1
                out.append("  ")
                i += 2
            elif ch == "-" and nxt == "/":
                depth -= 1
                out.append("  ")
                i += 2
            else:
                out.append("\n" if ch == "\n" else " ")
                i += 1
            continue
        if in_str:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(nxt)
                i += 2
            elif ch == '"':
                in_str = False
                i += 1
            else:
                i += 1
            continue
        if ch == '"':
            in_str = True
            out.append(ch)
            i += 1
        elif ch == "-" and nxt == "-":
            while i < n and src[i] != "\n":
                out.append(" ")
                i += 1
        elif ch == "/" and nxt == "-":
            depth = 1
            out.append("  ")
            i += 2
        else:
            out.append(ch)
            i += 1
    return "".join(out)


def discover_lake_targets(formal_dir: Path, repo_root: Path) -> tuple[list[str], Path | None]:
    # Prefer formal/lakefile*, but FrontierDoc keeps the Lake manifest at repo root.
    candidates = [
        formal_dir / "lakefile.lean",
        formal_dir / "lakefile.toml",
        repo_root / "lakefile.lean",
        repo_root / "lakefile.toml",
    ]
    for lf_lean in [candidates[0], candidates[2]]:
        if lf_lean.is_file():
            cleaned = strip_lean_comments(lf_lean.read_text(encoding="utf-8"))
            targets = [m.group(1).strip('"') for m in RE_LAKEFILE_LEAN_TARGET.finditer(cleaned)]
            return targets, lf_lean
    lf_toml = candidates[1] if candidates[1].is_file() else candidates[3]
    if lf_toml.is_file():
        txt = lf_toml.read_text(encoding="utf-8")
        targets = [m.group(1) for m in RE_LAKEFILE_TOML_TARGET.finditer(txt)]
        return targets, lf_toml
    return [], None


def audit_lean_workspace(
    repo_root: Path,
    *,
    formal_subdir: str = "formal",
    require_lake: bool = False,
    lake_bin: str = "lake",
    min_targets: int = 1,
    min_theorems: int = 1,
) -> dict[str, Any]:
    formal_dir = repo_root / formal_subdir
    violations: list[dict[str, Any]] = []

    if not formal_dir.is_dir():
        return {
            "schema_version": SCHEMA_VERSION,
            "ok": False,
            "formal_dir": formal_dir.as_posix(),
            "targets_count": 0,
            "theorems_count": 0,
            "files_checked": 0,
            "lake_executed": False,
            "lake_exit_code": None,
            "source_sha256": None,
            "violations_count": 1,
            "violations": [{"rule": "L0_MISSING_FORMAL_DIR", "detail": f"Directory not found: {formal_dir}"}],
        }

    targets, lakefile_path = discover_lake_targets(formal_dir, repo_root)
    if lakefile_path is None:
        violations.append({"rule": "L0_MISSING_LAKEFILE", "detail": f"Neither lakefile.lean nor lakefile.toml found in {formal_dir} or {repo_root}"})

    lean_files = sorted(
        p for p in formal_dir.rglob("*.lean")
        if p.name != "lakefile.lean" and ".lake" not in p.parts
    )
    if not lean_files:
        violations.append({"rule": "L0_NO_LEAN_FILES", "detail": f"No .lean source files found under {formal_dir}"})

    hasher = hashlib.sha256()
    if lakefile_path is not None:
        hasher.update(lakefile_path.name.encode("utf-8"))
        hasher.update(lakefile_path.read_bytes())

    per_file_theorems: dict[str, list[str]] = {}
    total_theorems = 0

    for lf in lean_files:
        rel = lf.relative_to(repo_root).as_posix()
        raw_bytes = lf.read_bytes()
        hasher.update(rel.encode("utf-8"))
        hasher.update(raw_bytes)
        src = raw_bytes.decode("utf-8", errors="replace")
        cleaned = strip_lean_comments(src)

        for rule_id, pat in RE_FORBIDDEN:
            for m in pat.finditer(cleaned):
                line_no = cleaned[: m.start()].count("\n") + 1
                violations.append({
                    "rule": rule_id,
                    "file": rel,
                    "line": line_no,
                    "token": m.group(0),
                })

        decls = [m.group(1) for m in RE_THEOREM_DECL.finditer(cleaned)]
        per_file_theorems[rel] = decls
        total_theorems += len(decls)

    if len(targets) < min_targets:
        violations.append({
            "rule": "L6_MIN_TARGETS_FLOOR",
            "detail": f"Found {len(targets)} targets < required min_targets={min_targets}",
        })
    if total_theorems < min_theorems:
        violations.append({
            "rule": "L6_MIN_THEOREMS_FLOOR",
            "detail": f"Found {total_theorems} theorems < required min_theorems={min_theorems}",
        })

    # Real lake build execution
    lake_executed = False
    lake_exit_code: int | None = None
    lake_stderr_tail = ""
    lake_exe = shutil.which(lake_bin) if not Path(lake_bin).is_file() else lake_bin
    if lake_exe is None:
        if require_lake:
            violations.append({
                "rule": "L7_LAKE_BINARY_MISSING",
                "detail": f"--require-lake set, but '{lake_bin}' binary not found on PATH",
            })
    else:
        try:
            proc = subprocess.run(
                [lake_exe, "build"],
                cwd=str(lakefile_path.parent if lakefile_path else formal_dir),
                capture_output=True,
                text=True,
                timeout=300,
            )
            lake_executed = True
            lake_exit_code = proc.returncode
            lake_stderr_tail = (proc.stderr or proc.stdout).strip()[-400:]
            if proc.returncode != 0:
                violations.append({
                    "rule": "L7_LAKE_BUILD_FAILED",
                    "detail": f"lake build exited rc={proc.returncode}: {lake_stderr_tail}",
                })
        except Exception as exc:
            violations.append({
                "rule": "L7_LAKE_EXEC_ERROR",
                "detail": str(exc),
            })

    return {
        "schema_version": SCHEMA_VERSION,
        "ok": len(violations) == 0,
        "formal_dir": formal_dir.relative_to(repo_root).as_posix(),
        "lakefile": lakefile_path.relative_to(repo_root).as_posix() if lakefile_path else None,
        "targets": targets,
        "targets_count": len(targets),
        "theorems_count": total_theorems,
        "files_checked": len(lean_files),
        "per_file_theorems": per_file_theorems,
        "lake_executed": lake_executed,
        "lake_exit_code": lake_exit_code,
        "require_lake": require_lake,
        "source_sha256": hasher.hexdigest(),
        "violations_count": len(violations),
        "violations": violations,
    }


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="fd_lean4_gate_selftest_") as td:
        root = Path(td)
        formal = root / "formal"
        formal.mkdir(parents=True)
        (formal / "lakefile.lean").write_text(
            'import Lake\nopen Lake DSL\npackage frontierdoc\nlean_lib DemoInvariants\nlean_lib ExtraInvariants\n',
            encoding="utf-8",
        )
        clean_lean = (
            "-- comment mentioning sorry and axiom and native_decide must NOT trip gate\n"
            "/- block comment with sorry and admit -/\n"
            "theorem demo_one : 1 + 1 = 2 := rfl\n"
            "lemma demo_two : True := trivial\n"
        )
        demo_file = formal / "DemoInvariants.lean"
        demo_file.write_text(clean_lean, encoding="utf-8")

        # Mock lake binary (PASS)
        ok_lake = root / "mock_lake_ok.py"
        ok_lake.write_text("#!/usr/bin/env python3\nimport sys\nprint('Build completed successfully.')\nsys.exit(0)\n", encoding="utf-8")
        ok_lake.chmod(ok_lake.stat().st_mode | stat.S_IXUSR)

        # Mock lake binary (FAIL)
        bad_lake = root / "mock_lake_fail.py"
        bad_lake.write_text("#!/usr/bin/env python3\nimport sys\nprint('error: type mismatch', file=sys.stderr)\nsys.exit(1)\n", encoding="utf-8")
        bad_lake.chmod(bad_lake.stat().st_mode | stat.S_IXUSR)

        # Baseline GREEN
        base = audit_lean_workspace(root, require_lake=True, lake_bin=str(ok_lake), min_targets=2, min_theorems=2)
        if not base["ok"] or base["targets_count"] != 2 or base["theorems_count"] != 2 or not base["lake_executed"]:
            print(f"LEAN4_GATE_SELF_TEST_BASELINE_FAILED: {base}", file=sys.stderr)
            return 1

        def check_mut(name: str, content: str, expected_rule: str, *, lake_bin_arg: str = str(ok_lake), min_t: int = 2) -> None:
            demo_file.write_text(content, encoding="utf-8")
            r = audit_lean_workspace(root, require_lake=True, lake_bin=lake_bin_arg, min_targets=2, min_theorems=min_t)
            rules = {v["rule"] for v in r["violations"]}
            if r["ok"] or expected_rule not in rules:
                raise RuntimeError(f"Mutation {name} missed! expected={expected_rule} got={r}")

        check_mut("M1_sorry", clean_lean + "theorem bad1 : False := by sorry\n", "L1_FORBIDDEN_SORRY")
        check_mut("M2_axiom", clean_lean + "axiom cheat : False\n", "L2_FORBIDDEN_AXIOM")
        check_mut("M3_native_decide", clean_lean + "theorem bad3 : 2 = 2 := by native_decide\n", "L3_FORBIDDEN_NATIVE_DECIDE")
        check_mut("M4_admit", clean_lean + "theorem bad4 : False := by admit\n", "L4_FORBIDDEN_ADMIT")
        check_mut("M5_zero_theorems", "-- empty\n", "L6_MIN_THEOREMS_FLOOR", min_t=1)
        check_mut("M6_min_theorems_floor", clean_lean, "L6_MIN_THEOREMS_FLOOR", min_t=5)
        check_mut("M7_require_lake_missing_binary", clean_lean, "L7_LAKE_BINARY_MISSING", lake_bin_arg=str(root / "no_such_lake"))
        check_mut("M8_require_lake_build_failure", clean_lean, "L7_LAKE_BUILD_FAILED", lake_bin_arg=str(bad_lake))

        # Root-level lakefile fallback (FrontierDoc layout): must stay GREEN.
        (formal / "lakefile.lean").unlink()
        (root / "lakefile.lean").write_text(
            "import Lake\nopen Lake DSL\npackage frontierdoc\nlean_lib DemoInvariants\nlean_lib ExtraInvariants\n",
            encoding="utf-8",
        )
        demo_file.write_text(clean_lean, encoding="utf-8")
        root_case = audit_lean_workspace(root, require_lake=True, lake_bin=str(ok_lake), min_targets=2, min_theorems=2)
        if not root_case["ok"] or root_case["lakefile"] != "lakefile.lean":
            print(f"LEAN4_GATE_SELF_TEST_ROOT_LAKEFILE_FAILED: {root_case}", file=sys.stderr)
            return 1

    print("LEAN4_ANTI_FALSE_GREEN_GATE_SELF_TEST_PASS (baseline=GREEN targets=2 theorems=2 lake=OK, mutations=8/8 RED_OK, root_lakefile=OK)")
    return 0


def main() -> int:
    default_repo_root = Path(__file__).resolve().parents[1]
    ap = argparse.ArgumentParser(description="FrontierDoc dev/v0.1.0 Anti-False-Green Lean 4 Gate")
    ap.add_argument("--repo-root", type=Path, default=default_repo_root)
    ap.add_argument("--formal-subdir", default="formal")
    ap.add_argument("--require-lake", action="store_true", help="Fail closed (rc=1) if lake binary is missing or lake build fails")
    ap.add_argument("--lake-bin", default="lake")
    ap.add_argument("--min-targets", type=int, default=1)
    ap.add_argument("--min-theorems", type=int, default=1)
    ap.add_argument("--json", action="store_true", dest="as_json")
    ap.add_argument("--receipt-out", type=Path, default=None, help="Optional path to write machine JSON receipt for Synchron")
    ap.add_argument("--self-test", action="store_true")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    res = audit_lean_workspace(
        repo_root=args.repo_root.resolve(),
        formal_subdir=args.formal_subdir,
        require_lake=args.require_lake,
        lake_bin=args.lake_bin,
        min_targets=args.min_targets,
        min_theorems=args.min_theorems,
    )
    if args.receipt_out is not None:
        args.receipt_out.parent.mkdir(parents=True, exist_ok=True)
        args.receipt_out.write_text(json.dumps(res, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    if args.as_json:
        print(json.dumps(res, ensure_ascii=False, indent=2))
    elif res["ok"]:
        print(
            f"LEAN4_ANTI_FALSE_GREEN_PASS targets={res['targets_count']} theorems={res['theorems_count']} "
            f"files={res['files_checked']} lake_executed={res['lake_executed']} sha256={res['source_sha256'][:12]}"
        )
    else:
        print(
            f"LEAN4_ANTI_FALSE_GREEN_FAIL targets={res['targets_count']} theorems={res['theorems_count']} "
            f"violations={res['violations_count']}",
            file=sys.stderr,
        )
        for v in res["violations"][:20]:
            print(f"  - {json.dumps(v, ensure_ascii=False)}", file=sys.stderr)
    return 0 if res["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
