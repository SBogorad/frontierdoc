#!/usr/bin/env python3
"""
FrontierDoc — Wave A2 Unified Gates Registry Auditor & Ratchet (`scripts/audit_gates_registry.py`).

Enforces:
  1. Single source of truth: `contracts/gates_registry_v1.json` is valid, all `argv`
     entries are structured lists (`shell=False`, no `sh -c`, no `|| true`, no `&&`).
  2. 100% coverage of all `scripts/verify_*.py` and `scripts/audit_*.py` in the repo
     (fails closed on any unregistered script).
  3. Legacy registry removal: fails closed if `contracts/laplace_shared_gates_registry_v1.json`
     still exists after migration (`LEGACY_REGISTRY_NOT_REMOVED`).
  4. External ratchet anchored at baseline commit `44ca1dea48162980f60f5cbd41e123939ee8586d`:
     blocks deletion of any gate, status downgrade (`required_active` -> `advisory_active`/`archived`),
     tier downgrade (`fast` -> `full`), or weakening of `negative_control` (`MEASURED` -> `UNMEASURED`)
     unless an explicit human-owner `waiver` entry is present.

Zero external dependencies (Python 3 stdlib only). Clean-Room MIT.
"""

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

DEFAULT_ROOT = Path(__file__).resolve().parent.parent
PINNED_BASELINE_COMMIT = "44ca1dea48162980f60f5cbd41e123939ee8586d"
LEGACY_REGISTRY_REL = "contracts/laplace_shared_gates_registry_v1.json"

STATUS_RANK = {"archived": 0, "advisory_active": 1, "required_active": 2}
TIER_RANK = {"full": 0, "fast": 1}
NEG_RANK = {"UNMEASURED": 0, "MEASURED": 1}

FORBIDDEN_ARGV_TOKENS = ("||", "&&", ";", "|", "$(", "`")
SHELL_BINARIES = frozenset({"sh", "bash", "zsh", "/bin/sh", "/bin/bash"})


def _load_json(path: Path) -> tuple[dict | None, str | None]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except OSError as exc:
        return None, f"REGISTRY_READ_FAIL: {exc}"
    except json.JSONDecodeError as exc:
        return None, f"REGISTRY_JSON_INVALID: {exc}"
    if not isinstance(data, dict):
        return None, "REGISTRY_NOT_OBJECT"
    return data, None


def _validate_structure(reg: dict) -> list[str]:
    errors: list[str] = []
    if reg.get("schema_version") != "gates_registry_v1":
        errors.append(f"SCHEMA_VERSION_INVALID: got {reg.get('schema_version')!r}")
    if reg.get("ratchet_baseline_commit") != PINNED_BASELINE_COMMIT:
        errors.append(
            f"RATCHET_BASELINE_COMMIT_MISMATCH: expected {PINNED_BASELINE_COMMIT}, got {reg.get('ratchet_baseline_commit')!r}"
        )
    replaces = reg.get("replaces_legacy_registries")
    if not isinstance(replaces, list) or LEGACY_REGISTRY_REL not in replaces:
        errors.append(f"LEGACY_MIGRATION_DECLARATION_MISSING: {LEGACY_REGISTRY_REL}")

    gates = reg.get("gates")
    if not isinstance(gates, list) or not gates:
        errors.append("GATES_LIST_EMPTY")
        return errors

    seen_ids: set[str] = set()
    seen_scripts: set[str] = set()
    for idx, g in enumerate(gates):
        if not isinstance(g, dict):
            errors.append(f"GATE_NOT_OBJECT: index={idx}")
            continue
        gid = g.get("gate_id")
        script = g.get("script")
        if not isinstance(gid, str) or not gid:
            errors.append(f"GATE_ID_INVALID: index={idx}")
        elif gid in seen_ids:
            errors.append(f"GATE_ID_DUPLICATE: {gid}")
        else:
            seen_ids.add(gid)

        if not isinstance(script, str) or not script.startswith("scripts/"):
            errors.append(f"GATE_SCRIPT_INVALID: {gid} -> {script!r}")
        elif script in seen_scripts:
            errors.append(f"GATE_SCRIPT_DUPLICATE: {script}")
        else:
            seen_scripts.add(script)

        if g.get("status") not in STATUS_RANK:
            errors.append(f"GATE_STATUS_INVALID: {gid} -> {g.get('status')!r}")
        if g.get("tier") not in TIER_RANK:
            errors.append(f"GATE_TIER_INVALID: {gid} -> {g.get('tier')!r}")

        argv = g.get("argv")
        if not isinstance(argv, list) or len(argv) < 2 or not all(isinstance(x, str) and x for x in argv):
            errors.append(f"ARGV_INVALID: {gid} -> must be non-empty list of strings (shell=False)")
        else:
            if Path(argv[0]).name in SHELL_BINARIES and "-c" in argv:
                errors.append(f"SHELL_INJECTION_FORBIDDEN: {gid} uses shell -c")
            for tok in argv:
                if any(bad in tok for bad in FORBIDDEN_ARGV_TOKENS):
                    errors.append(f"SHELL_INJECTION_FORBIDDEN: {gid} token={tok!r}")

        env_allow = g.get("env_allowlist")
        if not isinstance(env_allow, list) or not all(isinstance(x, str) and x for x in env_allow):
            errors.append(f"ENV_ALLOWLIST_INVALID: {gid}")

        nc = g.get("negative_control")
        if not isinstance(nc, dict) or nc.get("status") not in NEG_RANK:
            errors.append(f"NEGATIVE_CONTROL_INVALID: {gid}")
        elif nc.get("status") == "MEASURED":
            if not isinstance(nc.get("expected_exit"), int):
                errors.append(f"NEGATIVE_CONTROL_MISSING_EXIT: {gid}")
            if not isinstance(nc.get("expected_error_token"), str) or not nc.get("expected_error_token"):
                errors.append(f"NEGATIVE_CONTROL_MISSING_TOKEN: {gid}")

    return errors


def _has_waiver(reg: dict, gate_id: str, action: str) -> bool:
    for w in reg.get("waivers") or []:
        if (
            isinstance(w, dict)
            and w.get("gate_id") == gate_id
            and w.get("action") == action
            and isinstance(w.get("signed_by"), str)
            and w["signed_by"].strip().lower() in ("owner", "human_owner", "sergey_bogorad")
            and isinstance(w.get("reason"), str)
            and len(w["reason"].strip()) >= 5
        ):
            return True
    return False


def _compare_ratchet(baseline: dict, current: dict) -> list[str]:
    errors: list[str] = []
    cur_by_id = {g["gate_id"]: g for g in (current.get("gates") or []) if isinstance(g, dict) and "gate_id" in g}
    cur_by_script = {g["script"]: g for g in (current.get("gates") or []) if isinstance(g, dict) and "script" in g}

    for bg in baseline.get("gates") or []:
        if not isinstance(bg, dict):
            continue
        gid = bg.get("gate_id")
        script = bg.get("script")
        cg = cur_by_id.get(gid) or (cur_by_script.get(script) if script else None)
        if cg is None:
            if not _has_waiver(current, str(gid), "remove"):
                errors.append(f"RATCHET_GATE_REMOVED: {gid} ({script}) removed without owner waiver")
            continue

        b_status = bg.get("status")
        c_status = cg.get("status")
        if b_status in STATUS_RANK and c_status in STATUS_RANK:
            if STATUS_RANK[c_status] < STATUS_RANK[b_status]:
                if not _has_waiver(current, str(gid), "downgrade_status"):
                    errors.append(f"RATCHET_STATUS_DOWNGRADED: {gid} {b_status} -> {c_status}")

        b_tier = bg.get("tier")
        c_tier = cg.get("tier")
        if b_tier in TIER_RANK and c_tier in TIER_RANK:
            if TIER_RANK[c_tier] < TIER_RANK[b_tier]:
                if not _has_waiver(current, str(gid), "downgrade_tier"):
                    errors.append(f"RATCHET_TIER_DOWNGRADED: {gid} {b_tier} -> {c_tier}")

        b_nc = (bg.get("negative_control") or {}).get("status")
        c_nc = (cg.get("negative_control") or {}).get("status")
        if b_nc in NEG_RANK and c_nc in NEG_RANK:
            if NEG_RANK[c_nc] < NEG_RANK[b_nc]:
                if not _has_waiver(current, str(gid), "weaken_negative_control"):
                    errors.append(f"RATCHET_NEGATIVE_CONTROL_WEAKENED: {gid} {b_nc} -> {c_nc}")

    return errors


def _load_git_baseline(repo_root: Path, commit: str) -> dict | None:
    if not shutil.which("git"):
        return None
    for rel in ("contracts/gates_registry_v1.json", LEGACY_REGISTRY_REL):
        proc = subprocess.run(
            ["git", "show", f"{commit}:{rel}"],
            cwd=str(repo_root),
            capture_output=True,
            text=True,
        )
        if proc.returncode == 0 and proc.stdout.strip():
            try:
                data = json.loads(proc.stdout)
                if isinstance(data, dict):
                    return data
            except json.JSONDecodeError:
                pass
    return None


def audit_repo(
    repo_root: Path,
    registry_path: Path | None = None,
    baseline_registry_path: Path | None = None,
    allow_legacy_file: bool = False,
) -> tuple[int, list[str], dict]:
    errors: list[str] = []
    reg_file = registry_path or (repo_root / "contracts" / "gates_registry_v1.json")
    reg, load_err = _load_json(reg_file)
    if load_err or reg is None:
        return 1, [load_err or "REGISTRY_LOAD_FAIL"], {}

    errors.extend(_validate_structure(reg))

    # Legacy registry must be removed after migration.
    legacy_file = repo_root / LEGACY_REGISTRY_REL
    if not allow_legacy_file and legacy_file.exists():
        errors.append(
            f"LEGACY_REGISTRY_NOT_REMOVED: {LEGACY_REGISTRY_REL} must be deleted after migration to gates_registry_v1.json"
        )

    # 100% coverage of scripts/verify_*.py and scripts/audit_*.py
    registered_scripts = {
        g["script"] for g in (reg.get("gates") or []) if isinstance(g, dict) and isinstance(g.get("script"), str)
    }
    scripts_dir = repo_root / "scripts"
    discovered: set[str] = set()
    if scripts_dir.is_dir():
        for p in scripts_dir.rglob("*.py"):
            if p.name.startswith("verify_") or p.name.startswith("audit_"):
                rel = p.relative_to(repo_root).as_posix()
                discovered.add(rel)
                if rel not in registered_scripts:
                    errors.append(f"UNREGISTERED_SCRIPT_FORBIDDEN: {rel}")

    # Ratchet comparison against baseline (explicit file or pinned git commit 44ca1de...).
    baseline: dict | None = None
    ratchet_source = "none"
    if baseline_registry_path is not None:
        baseline, b_err = _load_json(baseline_registry_path)
        if b_err:
            errors.append(f"BASELINE_LOAD_FAIL: {b_err}")
        else:
            ratchet_source = str(baseline_registry_path)
    else:
        baseline = _load_git_baseline(repo_root, PINNED_BASELINE_COMMIT)
        if baseline is not None:
            ratchet_source = f"git:{PINNED_BASELINE_COMMIT[:7]}"

    if baseline is not None:
        errors.extend(_compare_ratchet(baseline, reg))

    stats = {
        "total_gates": len(reg.get("gates") or []),
        "discovered_verify_audit_scripts": len(discovered),
        "ratchet_source": ratchet_source,
        "legacy_removed": not legacy_file.exists(),
    }
    return (0 if not errors else 1), errors, stats


def run_self_test() -> int:
    with tempfile.TemporaryDirectory(prefix="gates_reg_st_") as td:
        root = Path(td) / "repo"
        (root / "contracts").mkdir(parents=True)
        (root / "scripts").mkdir(parents=True)
        (root / "scripts" / "verify_alpha.py").write_text("# alpha\n", encoding="utf-8")
        (root / "scripts" / "audit_beta.py").write_text("# beta\n", encoding="utf-8")

        base_reg = {
            "schema_version": "gates_registry_v1",
            "version": "1.0.0",
            "ratchet_baseline_commit": PINNED_BASELINE_COMMIT,
            "replaces_legacy_registries": [LEGACY_REGISTRY_REL],
            "gates": [
                {
                    "gate_id": "alpha",
                    "script": "scripts/verify_alpha.py",
                    "status": "required_active",
                    "tier": "fast",
                    "owner": "laplace",
                    "argv": ["python3", "-O", "scripts/verify_alpha.py"],
                    "env_allowlist": ["PATH", "HOME"],
                    "negative_control": {
                        "status": "MEASURED",
                        "expected_exit": 1,
                        "expected_error_token": "ALPHA_FAIL",
                        "mutation_applied_check": True,
                    },
                },
                {
                    "gate_id": "beta",
                    "script": "scripts/audit_beta.py",
                    "status": "advisory_active",
                    "tier": "full",
                    "owner": "laplace",
                    "argv": ["python3", "-O", "scripts/audit_beta.py"],
                    "env_allowlist": ["PATH", "HOME"],
                    "negative_control": {"status": "UNMEASURED"},
                },
            ],
        }
        reg_file = root / "contracts" / "gates_registry_v1.json"
        base_file = Path(td) / "baseline.json"
        reg_file.write_text(json.dumps(base_reg, indent=2), encoding="utf-8")
        base_file.write_text(json.dumps(base_reg, indent=2), encoding="utf-8")

        rc0, errs0, _ = audit_repo(root, baseline_registry_path=base_file)
        if rc0 != 0:
            print(f"GATES_REGISTRY_AUDIT_SELFTEST_FAIL baseline={errs0}")
            return 1

        def clone_repo(name: str) -> Path:
            d = Path(td) / name
            shutil.copytree(root, d)
            return d

        checks: list[tuple[str, bool, str]] = []

        # M1: unregistered script
        d1 = clone_repo("m1")
        (d1 / "scripts" / "verify_rogue.py").write_text("# rogue\n", encoding="utf-8")
        rc1, e1, _ = audit_repo(d1, baseline_registry_path=base_file)
        checks.append(("M1_UNREGISTERED_SCRIPT_BLOCKED", rc1 == 1 and any("UNREGISTERED_SCRIPT_FORBIDDEN" in x for x in e1), str(e1)))

        # M2: legacy registry still present
        d2 = clone_repo("m2")
        (d2 / LEGACY_REGISTRY_REL).write_text("{}\n", encoding="utf-8")
        rc2, e2, _ = audit_repo(d2, baseline_registry_path=base_file)
        checks.append(("M2_LEGACY_REGISTRY_STILL_PRESENT_BLOCKED", rc2 == 1 and any("LEGACY_REGISTRY_NOT_REMOVED" in x for x in e2), str(e2)))

        # M3: shell injection in argv
        d3 = clone_repo("m3")
        m3 = json.loads((d3 / "contracts" / "gates_registry_v1.json").read_text(encoding="utf-8"))
        m3["gates"][0]["argv"] = ["sh", "-c", "python3 scripts/verify_alpha.py || true"]
        (d3 / "contracts" / "gates_registry_v1.json").write_text(json.dumps(m3), encoding="utf-8")
        rc3, e3, _ = audit_repo(d3, baseline_registry_path=base_file)
        checks.append(("M3_SHELL_INJECTION_IN_ARGV_BLOCKED", rc3 == 1 and any("SHELL_INJECTION_FORBIDDEN" in x for x in e3), str(e3)))

        # M4: ratchet blocks gate removal
        d4 = clone_repo("m4")
        (d4 / "scripts" / "audit_beta.py").unlink()
        m4 = json.loads((d4 / "contracts" / "gates_registry_v1.json").read_text(encoding="utf-8"))
        m4["gates"] = [g for g in m4["gates"] if g["gate_id"] != "beta"]
        (d4 / "contracts" / "gates_registry_v1.json").write_text(json.dumps(m4), encoding="utf-8")
        rc4, e4, _ = audit_repo(d4, baseline_registry_path=base_file)
        checks.append(("M4_RATCHET_GATE_DELETED_BLOCKED", rc4 == 1 and any("RATCHET_GATE_REMOVED" in x for x in e4), str(e4)))

        # M5: ratchet blocks status downgrade
        d5 = clone_repo("m5")
        m5 = json.loads((d5 / "contracts" / "gates_registry_v1.json").read_text(encoding="utf-8"))
        m5["gates"][0]["status"] = "archived"
        (d5 / "contracts" / "gates_registry_v1.json").write_text(json.dumps(m5), encoding="utf-8")
        rc5, e5, _ = audit_repo(d5, baseline_registry_path=base_file)
        checks.append(("M5_RATCHET_STATUS_DOWNGRADE_BLOCKED", rc5 == 1 and any("RATCHET_STATUS_DOWNGRADED" in x for x in e5), str(e5)))

        # M6: ratchet blocks negative_control weakening
        d6 = clone_repo("m6")
        m6 = json.loads((d6 / "contracts" / "gates_registry_v1.json").read_text(encoding="utf-8"))
        m6["gates"][0]["negative_control"] = {"status": "UNMEASURED"}
        (d6 / "contracts" / "gates_registry_v1.json").write_text(json.dumps(m6), encoding="utf-8")
        rc6, e6, _ = audit_repo(d6, baseline_registry_path=base_file)
        checks.append(("M6_RATCHET_NEGATIVE_CONTROL_WEAKENED_BLOCKED", rc6 == 1 and any("RATCHET_NEGATIVE_CONTROL_WEAKENED" in x for x in e6), str(e6)))

        passed = 0
        for label, ok, detail in checks:
            print(f"  [{'RED_OK' if ok else 'MISS'}] {label} -> {detail}")
            if ok:
                passed += 1
        if passed == len(checks):
            print(f"GATES_REGISTRY_AUDIT_SELFTEST_PASS {passed}/{len(checks)}")
            return 0
        print(f"GATES_REGISTRY_AUDIT_SELFTEST_FAIL {passed}/{len(checks)}")
        return 1


def main() -> int:
    ap = argparse.ArgumentParser(description="Audit unified contracts/gates_registry_v1.json with ratchet from 44ca1de")
    ap.add_argument("--repo-root", default=str(DEFAULT_ROOT), help="Repository root")
    ap.add_argument("--registry", default=None, help="Override path to gates_registry_v1.json")
    ap.add_argument("--baseline-registry", default=None, help="Explicit baseline registry JSON for ratchet")
    ap.add_argument("--self-test", action="store_true", help="Run 6/6 negative-control self-test")
    args = ap.parse_args()

    if args.self_test:
        return run_self_test()

    rc, errs, stats = audit_repo(
        Path(args.repo_root).resolve(),
        registry_path=Path(args.registry).resolve() if args.registry else None,
        baseline_registry_path=Path(args.baseline_registry).resolve() if args.baseline_registry else None,
    )
    if rc == 0:
        print(
            f"GATES_REGISTRY_AUDIT_PASS total_gates={stats['total_gates']} "
            f"discovered_scripts={stats['discovered_verify_audit_scripts']} "
            f"legacy_removed={stats['legacy_removed']} ratchet={stats['ratchet_source']}"
        )
        return 0
    for e in errs:
        print(f"FAIL: {e}", file=sys.stderr)
    print(f"GATES_REGISTRY_AUDIT_FAIL errors={len(errs)}")
    return 1


if __name__ == "__main__":
    sys.exit(main())
