#!/usr/bin/env python3
"""
FrontierDoc — Wave A1 Fail-Closed Toolchain Probe (`scripts/toolchain_probe.py`).

Verifies installed binaries and lock/contract parity against the single source
of truth in the repository:
  - `mise.toml` (forbids duplicate `.mise.toml` per Quality Gates #322 / #342),
  - `lean-toolchain` (`leanprover/lean4:v4.9.0`),
  - `manifest.toml` and `mix.lock` (presence + non-empty + SHA-256 fingerprint),
  - `Dockerfile` parity with `mise.toml` (`erlang`, `elixir`, `gleam`).

Profiles (`--profile`):
  - `sandbox`: verifies contract/lock files + `python3`, `node`, `bash`.
  - `local` / `vps` / `ci`: additionally probes `erl`, `elixir`, `gleam`, `lean`, `lake`
    (and `bun` if `--require-bun`) against exact versions declared in `mise.toml`
    and `lean-toolchain`. Fail-closed on missing binary or version drift.

Zero external dependencies (Python 3.11+ stdlib `tomllib`). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parent.parent


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 16), b""):
            h.update(chunk)
    return h.hexdigest()


def _parse_contract(repo_root: Path) -> tuple[dict, list[str]]:
    errors: list[str] = []
    contract: dict = {
        "mise_tools": {},
        "lean_toolchain": None,
        "lockfiles": {},
        "dockerfile_parity": "unchecked",
    }

    mise_path = repo_root / "mise.toml"
    dot_mise = repo_root / ".mise.toml"
    if dot_mise.exists():
        errors.append("DUPLICATE_MISE_TOML_FORBIDDEN: .mise.toml coexists with mise.toml")
    if not mise_path.is_file():
        errors.append("MISE_TOML_MISSING: mise.toml not found")
    else:
        try:
            data = tomllib.loads(mise_path.read_text(encoding="utf-8"))
            tools = data.get("tools") or {}
            if not isinstance(tools, dict) or not tools:
                errors.append("MISE_TOML_EMPTY_TOOLS: [tools] section missing or empty")
            else:
                contract["mise_tools"] = {str(k): str(v) for k, v in tools.items()}
                contract["lockfiles"]["mise.toml"] = _sha256_file(mise_path)
        except Exception as exc:
            errors.append(f"MISE_TOML_PARSE_FAIL: {exc}")

    lean_path = repo_root / "lean-toolchain"
    if not lean_path.is_file():
        errors.append("LEAN_TOOLCHAIN_MISSING: lean-toolchain not found")
    else:
        lt = lean_path.read_text(encoding="utf-8").strip()
        if not lt:
            errors.append("LEAN_TOOLCHAIN_EMPTY: lean-toolchain is empty")
        else:
            contract["lean_toolchain"] = lt
            contract["lockfiles"]["lean-toolchain"] = _sha256_file(lean_path)

    for lf in ("manifest.toml", "mix.lock"):
        p = repo_root / lf
        if not p.is_file() or p.stat().st_size == 0:
            errors.append(f"LOCKFILE_MISSING: {lf} missing or empty")
        else:
            contract["lockfiles"][lf] = _sha256_file(p)

    df_path = repo_root / "Dockerfile"
    if df_path.is_file() and contract["mise_tools"]:
        df_src = df_path.read_text(encoding="utf-8", errors="replace")
        tools = contract["mise_tools"]
        erl_ver = tools.get("erlang", "")
        elx_raw = tools.get("elixir", "")
        elx_ver = elx_raw.split("-otp-")[0] if elx_raw else ""
        gleam_ver = tools.get("gleam", "")
        parity_errs: list[str] = []
        if elx_ver and erl_ver:
            expected_base = f"elixir:{elx_ver}-erlang-{erl_ver}"
            if expected_base not in df_src:
                parity_errs.append(f"DOCKERFILE_VERSION_DRIFT: expected {expected_base} in Dockerfile")
        if gleam_ver and f"gleam-v{gleam_ver}" not in df_src and f"v{gleam_ver}" not in df_src:
            parity_errs.append(f"DOCKERFILE_VERSION_DRIFT: expected gleam {gleam_ver} in Dockerfile")
        if parity_errs:
            errors.extend(parity_errs)
            contract["dockerfile_parity"] = "drift"
        else:
            contract["dockerfile_parity"] = "ok"
            contract["lockfiles"]["Dockerfile"] = _sha256_file(df_path)

    return contract, errors


def _run_version_cmd(argv: list[str]) -> tuple[bool, str]:
    if not shutil.which(argv[0]):
        return False, "NOT_FOUND"
    try:
        proc = subprocess.run(argv, capture_output=True, text=True, timeout=15)
    except OSError as exc:
        return False, f"OS_ERROR: {exc}"
    out = (proc.stdout or proc.stderr or "").strip()
    if proc.returncode != 0:
        return False, f"RC_{proc.returncode}: {out[:120]}"
    return True, out


def probe_binaries(
    contract: dict,
    profile: str,
    require_bun: bool = False,
    mock_versions: dict[str, str] | None = None,
) -> tuple[dict[str, str], list[str]]:
    observed: dict[str, str] = {}
    errors: list[str] = []

    def get_ver(name: str, argv: list[str]) -> tuple[bool, str]:
        if mock_versions is not None:
            if name not in mock_versions:
                return False, "NOT_FOUND"
            return True, mock_versions[name]
        return _run_version_cmd(argv)

    # Always check core scripting tools
    for name, argv in (
        ("python3", [sys.executable, "--version"]),
        ("bash", ["bash", "--version"]),
        ("node", ["node", "--version"]),
    ):
        ok, out = get_ver(name, argv)
        observed[name] = out.splitlines()[0] if out else "EMPTY"
        if not ok:
            errors.append(f"BINARY_MISSING_{name.upper()}: {out}")

    if profile == "sandbox":
        return observed, errors

    tools = contract.get("mise_tools") or {}
    expected_otp = tools.get("erlang", "").split(".")[0]
    expected_elixir = tools.get("elixir", "").split("-otp-")[0]
    expected_gleam = tools.get("gleam", "")
    expected_bun = tools.get("bun", "")
    lean_tc = contract.get("lean_toolchain") or ""
    m_lean = re.search(r"v(\d+\.\d+\.\d+)", lean_tc)
    expected_lean = m_lean.group(1) if m_lean else ""

    checks = [
        ("erl", ["erl", "-noshell", "-eval", 'io:format("~s~n", [erlang:system_info(otp_release)]), halt().'], expected_otp),
        ("elixir", ["elixir", "--version"], expected_elixir),
        ("gleam", ["gleam", "--version"], expected_gleam),
        ("lean", ["lean", "--version"], expected_lean),
        ("lake", ["lake", "--version"], expected_lean),
    ]
    if require_bun or profile == "vps":
        checks.append(("bun", ["bun", "--version"], expected_bun))

    for name, argv, expected_sub in checks:
        ok, out = get_ver(name, argv)
        observed[name] = out.splitlines()[0] if out else "EMPTY"
        if not ok:
            errors.append(f"BINARY_MISSING_{name.upper()}: {out}")
        elif expected_sub and expected_sub not in out:
            errors.append(
                f"BINARY_VERSION_MISMATCH_{name.upper()}: expected={expected_sub} observed={observed[name]!r}"
            )

    return observed, errors


def run_probe(repo_root: Path, profile: str, require_bun: bool = False) -> tuple[int, dict]:
    contract, c_errs = _parse_contract(repo_root)
    observed, b_errs = probe_binaries(contract, profile=profile, require_bun=require_bun)
    all_errs = c_errs + b_errs
    report = {
        "schema_version": "toolchain_probe_report_v1",
        "profile": profile,
        "status": "PASS" if not all_errs else "FAIL",
        "contract": contract,
        "observed": observed,
        "errors": all_errs,
    }
    return (0 if not all_errs else 1), report


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="toolchain_probe_st_") as td:
        base = Path(td) / "base"
        base.mkdir()
        (base / "mise.toml").write_text(
            '[tools]\nerlang = "27.2"\nelixir = "1.18.2-otp-27"\ngleam = "1.19.2"\nbun = "1.4.2"\n',
            encoding="utf-8",
        )
        (base / "lean-toolchain").write_text("leanprover/lean4:v4.9.0\n", encoding="utf-8")
        (base / "manifest.toml").write_text("packages = []\n", encoding="utf-8")
        (base / "mix.lock").write_text("%{}\n", encoding="utf-8")
        (base / "Dockerfile").write_text(
            "FROM hexpm/elixir:1.18.2-erlang-27.2-alpine-3.21.2\n# gleam-v1.19.2\n",
            encoding="utf-8",
        )

        # Baseline GREEN
        rc0, rep0 = run_probe(base, profile="sandbox")
        if rc0 != 0:
            print(f"TOOLCHAIN_PROBE_SELFTEST_FAIL baseline={rep0['errors']}")
            return 1

        def copy_base(name: str) -> Path:
            d = Path(td) / name
            shutil.copytree(base, d)
            return d

        checks: list[tuple[str, bool, str]] = []

        # M1: duplicate .mise.toml
        d1 = copy_base("m1")
        (d1 / ".mise.toml").write_text('[tools]\ngleam = "1.14.0"\n', encoding="utf-8")
        rc1, r1 = run_probe(d1, profile="sandbox")
        checks.append(("M1_DUPLICATE_DOT_MISE_TOML", rc1 == 1 and any("DUPLICATE_MISE_TOML_FORBIDDEN" in e for e in r1["errors"]), str(r1["errors"])))

        # M2: Dockerfile version drift (with mutation_applied_check)
        d2 = copy_base("m2")
        before = (d2 / "Dockerfile").read_text(encoding="utf-8")
        after = before.replace("1.19.2", "1.14.0")
        assert after != before, "mutation not applied"
        (d2 / "Dockerfile").write_text(after, encoding="utf-8")
        rc2, r2 = run_probe(d2, profile="sandbox")
        checks.append(("M2_DOCKERFILE_VERSION_DRIFT", rc2 == 1 and any("DOCKERFILE_VERSION_DRIFT" in e for e in r2["errors"]), str(r2["errors"])))

        # M3: missing lean-toolchain
        d3 = copy_base("m3")
        (d3 / "lean-toolchain").unlink()
        rc3, r3 = run_probe(d3, profile="sandbox")
        checks.append(("M3_MISSING_LEAN_TOOLCHAIN", rc3 == 1 and any("LEAN_TOOLCHAIN_MISSING" in e for e in r3["errors"]), str(r3["errors"])))

        # M4: missing mix.lock
        d4 = copy_base("m4")
        (d4 / "mix.lock").unlink()
        rc4, r4 = run_probe(d4, profile="sandbox")
        checks.append(("M4_MISSING_LOCKFILE", rc4 == 1 and any("LOCKFILE_MISSING" in e for e in r4["errors"]), str(r4["errors"])))

        # M5: binary version mismatch under ci profile
        c5, _ = _parse_contract(base)
        _, b5_errs = probe_binaries(
            c5,
            profile="ci",
            mock_versions={
                "python3": "Python 3.11.2",
                "bash": "GNU bash 5.2",
                "node": "v26.13.1",
                "erl": "27",
                "elixir": "Elixir 1.18.2 (compiled with Erlang/OTP 27)",
                "gleam": "gleam 1.14.0",  # mismatch vs 1.19.2
                "lean": "Lean (version 4.9.0)",
                "lake": "Lake version 5.0.0 (Lean version 4.9.0)",
            },
        )
        checks.append(("M5_BINARY_VERSION_MISMATCH", any("BINARY_VERSION_MISMATCH_GLEAM" in e for e in b5_errs), str(b5_errs)))

        passed = 0
        for label, ok, detail in checks:
            print(f"  [{'RED_OK' if ok else 'MISS'}] {label} -> {detail}")
            if ok:
                passed += 1
        if passed == len(checks):
            print(f"TOOLCHAIN_PROBE_SELFTEST_PASS {passed}/{len(checks)}")
            return 0
        print(f"TOOLCHAIN_PROBE_SELFTEST_FAIL {passed}/{len(checks)}")
        return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Fail-closed toolchain contract probe (Wave A1)")
    ap.add_argument("--repo-root", default=str(DEFAULT_ROOT), help="Repository root")
    ap.add_argument("--profile", choices=("sandbox", "local", "vps", "ci"), default="sandbox", help="Environment profile")
    ap.add_argument("--require-bun", action="store_true", help="Require bun binary even outside vps profile")
    ap.add_argument("--json-out", default=None, help="Write JSON probe report to path")
    ap.add_argument("--self-test", action="store_true", help="Run 5/5 negative-control self-test")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    rc, report = run_probe(Path(args.repo_root).resolve(), profile=args.profile, require_bun=args.require_bun)
    if args.json_out:
        Path(args.json_out).write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    if rc == 0:
        print(
            f"TOOLCHAIN_PROBE_PASS profile={args.profile} "
            f"dockerfile_parity={report['contract']['dockerfile_parity']} "
            f"lockfiles={len(report['contract']['lockfiles'])}"
        )
        return 0
    for err in report["errors"]:
        print(f"FAIL: {err}", file=sys.stderr)
    print(f"TOOLCHAIN_PROBE_FAIL profile={args.profile} errors={len(report['errors'])}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
