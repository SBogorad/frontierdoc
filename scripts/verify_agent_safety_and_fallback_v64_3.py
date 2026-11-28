#!/usr/bin/env python3
"""Laplace Fail-Closed verifier for v64.3.0 formal/AgentSafetyAndFallbackInvariants.lean + TCO stop-factor.
Includes mandatory `lake build AgentSafetyAndFallbackInvariants` (--require-lake / CI=true).
Zero external dependencies.
"""
import argparse
import json
import os
import re
import shutil
import subprocess
import sys

EXPECTED_THEOREMS = [
    "kya01_active_key_strict_admission",
    "kya02_retired_preserves_historical_wal_verification",
    "kya03_agent_delegation_cannot_sign_or_reset_kill_switch",
    "t29_01_kill_switch_guaranteed_within_k_failures",
    "t29_02_human_fallback_preserves_transitions",
    "tbl01_tabel_rank_order_and_human_gate",
    "tbl02_for_signature_folder_sound_and_complete",
    "mc01_p95_monotone_under_no_norm_growth",
]

FORBIDDEN_LEAN = [
    (r"(?m)^\s*import\s+", "import statement"),
    (r"\bsorry\b", "sorry"),
    (r"\baxiom\b", "axiom"),
    (r"\bnative_decide\b", "native_decide"),
    (r"\bpartial\s+def\b", "partial def"),
    (r"\bunsafe\b", "unsafe"),
]


def strip_lean_comments(src: str) -> str:
    no_block = re.sub(r"/-.*?-/", "", src, flags=re.DOTALL)
    return re.sub(r"--[^\n]*", "", no_block)


def audit_lean_file(lean_path: str) -> None:
    src = open(lean_path, "r", encoding="utf-8").read()
    code_only = strip_lean_comments(src)
    for pat, label in FORBIDDEN_LEAN:
        if re.search(pat, code_only):
            raise AssertionError(f"Forbidden Lean construct found: {label}")
    found = re.findall(r"(?m)^theorem\s+([a-zA-Z0-9_]+)\b", code_only)
    if found != EXPECTED_THEOREMS:
        raise AssertionError(f"Theorem list mismatch: found={found}, expected={EXPECTED_THEOREMS}")
    print(f"[PASS] lean_static_audit: {len(found)}/8 theorems (KYA-01..03, T29-01..02, TBL-01..02, MC-01), 0 imports, 0 sorry, 0 axioms")


def find_lake_root(start_dir: str) -> str | None:
    cur = os.path.abspath(start_dir)
    for _ in range(5):
        if os.path.isfile(os.path.join(cur, "lakefile.lean")) or os.path.isfile(os.path.join(cur, "lakefile.toml")):
            return cur
        formal_sub = os.path.join(cur, "formal")
        if os.path.isfile(os.path.join(formal_sub, "lakefile.lean")) or os.path.isfile(os.path.join(formal_sub, "lakefile.toml")):
            return formal_sub
        parent = os.path.dirname(cur)
        if parent == cur:
            break
        cur = parent
    return None


def run_lake_build(repo_root: str, require_lake: bool) -> None:
    lake_bin = shutil.which("lake")
    lake_dir = find_lake_root(repo_root)
    if not lake_bin:
        msg = "lake binary not found in PATH"
        if require_lake:
            raise RuntimeError(f"FAIL-CLOSED: {msg} (--require-lake / CI active)")
        print(f"[WARN] lake_build: SKIPPED ({msg}; pass --require-lake in CI)")
        return
    if not lake_dir:
        msg = "lakefile.lean / lakefile.toml not found near repo root"
        if require_lake:
            raise RuntimeError(f"FAIL-CLOSED: {msg} (--require-lake / CI active)")
        print(f"[WARN] lake_build: SKIPPED ({msg})")
        return

    cmd = [lake_bin, "build", "AgentSafetyAndFallbackInvariants"]
    proc = subprocess.run(cmd, cwd=lake_dir, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise RuntimeError(f"FAIL-CLOSED: `lake build AgentSafetyAndFallbackInvariants` failed (rc={proc.returncode})")
    print(f"[PASS] lake_build: `lake build AgentSafetyAndFallbackInvariants` succeeded in {lake_dir} (rc=0)")


def evaluate_tco_stop_factor(sc: dict, warn_margin_rub: float = 50.0) -> tuple[float, str]:
    net = sc["delta_t_human_h"] * sc["c_hour_rub"] - (
        sc["c_tokens_rub"] + sc["c_review_rub"] + sc["p_error"] * sc["l_incident_rub"]
    )
    if net <= 0.0:
        return (round(net, 4), "AUTO_STOP")
    if net < warn_margin_rub:
        return (round(net, 4), "WARN")
    return (round(net, 4), "RUN")


def audit_tco_policy(policy_path: str) -> None:
    policy = json.loads(open(policy_path, encoding="utf-8").read())
    warn_margin = float(policy["defaults"]["warn_margin_rub"])
    for sc in policy["reference_scenarios"]:
        net, verdict = evaluate_tco_stop_factor(sc, warn_margin)
        assert abs(net - sc["expected_net_effect_rub"]) < 1e-6, f"{sc['id']}: net={net} != {sc['expected_net_effect_rub']}"
        assert verdict == sc["expected_verdict"], f"{sc['id']}: verdict={verdict} != {sc['expected_verdict']}"
    print(f"[PASS] tco_stop_factor_audit: {len(policy['reference_scenarios'])}/3 scenarios verified (RUN / AUTO_STOP / exact-zero AUTO_STOP)")


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify AgentSafetyAndFallbackInvariants.lean + lake build + TCO stop-factor")
    parser.add_argument(
        "--require-lake",
        action="store_true",
        default=os.environ.get("CI", "").lower() in ("1", "true", "yes")
        or os.environ.get("REQUIRE_LAKE", "").lower() in ("1", "true", "yes"),
        help="Fail closed if `lake` or lakefile is missing (auto-enabled when CI=true or REQUIRE_LAKE=1).",
    )
    args = parser.parse_args()

    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    audit_lean_file(os.path.join(here, "formal", "AgentSafetyAndFallbackInvariants.lean"))
    run_lake_build(here, require_lake=args.require_lake)
    audit_tco_policy(os.path.join(here, "config", "tco_stop_factor_policy_v64_3.json"))
    print("V64_3_AGENT_SAFETY_AND_FALLBACK_VERIFY_PASS")


if __name__ == "__main__":
    main()
