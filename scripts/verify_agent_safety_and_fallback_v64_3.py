#!/usr/bin/env python3
"""Laplace Fail-Closed verifier for v64.3.0 formal/AgentSafetyAndFallbackInvariants.lean + TCO stop-factor.
Includes mandatory `lake build AgentSafetyAndFallbackInvariants` (--require-lake / CI=true).
Updated for ADR-008: name-based theorem reconciliation aware of deletions and restorations.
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

def _adr008_deprecated_names(repo_root: str, filename: str) -> set[str]:
    """Read theorem names deprecated for `filename` from contracts/adr008_deprecated_63_tautologies.json."""
    manifest = os.path.join(repo_root, "contracts", "adr008_deprecated_63_tautologies.json")
    if not os.path.isfile(manifest):
        return set()
    try:
        with open(manifest, "r", encoding="utf-8") as f:
            data = json.load(f)
    except Exception:
        return set()
    items = data.get("violations") or data.get("items") or []
    names: set[str] = set()
    for item in items:
        if not isinstance(item, dict):
            continue
        item_file = str(item.get("file") or "")
        if item_file == filename or os.path.basename(item_file) == filename:
            raw_name = (
                item.get("theorem")
                or item.get("name")
                or item.get("theorem_name")
                or item.get("symbol")
                or item.get("lemma")
                or item.get("decl")
                or item.get("identifier")
                or ""
            )
            if raw_name:
                names.add(str(raw_name).split(".")[-1])
    return names


def _adr008_reconcile_theorems(
    repo_root: str,
    filename: str,
    baseline_theorems: list[str],
    found_theorems: list[str],
) -> dict:
    """Name-aware ADR-008 reconciliation (safe under both deletions and restorations).

    Rules:
    - Every non-deprecated baseline theorem MUST be present (missing -> FAIL).
    - Every found theorem MUST belong to baseline_theorems (unexpected -> FAIL).
    - Deprecated theorems listed in the ADR-008 manifest may be absent (removed)
      OR present (restored substantively after ADR-008, e.g. LegalBaselineInvariants).
    - Relative declaration order of present theorems MUST match baseline_theorems.
    """
    deprecated = _adr008_deprecated_names(repo_root, filename)
    baseline_set = set(baseline_theorems)
    found_set = set(found_theorems)

    mandatory = [t for t in baseline_theorems if t not in deprecated]
    missing_mandatory = [t for t in mandatory if t not in found_set]
    unexpected = [t for t in found_theorems if t not in baseline_set]
    removed = [t for t in baseline_theorems if t in deprecated and t not in found_set]
    restored = [t for t in baseline_theorems if t in deprecated and t in found_set]
    expected_order = [t for t in baseline_theorems if t in found_set]
    order_ok = found_theorems == expected_order

    ok = (
        len(found_theorems) > 0
        and len(missing_mandatory) == 0
        and len(unexpected) == 0
        and order_ok
    )
    return {
        "ok": ok,
        "found_count": len(found_theorems),
        "baseline_count": len(baseline_theorems),
        "mandatory_count": len(mandatory),
        "missing_mandatory": missing_mandatory,
        "unexpected": unexpected,
        "removed_by_adr008": removed,
        "restored_after_adr008": restored,
        "order_ok": order_ok,
    }


def strip_lean_comments(src: str) -> str:
    no_block = re.sub(r"/-.*?-/", "", src, flags=re.DOTALL)
    return re.sub(r"--[^\n]*", "", no_block)


def audit_lean_file(lean_path: str, repo_root: str) -> None:
    with open(lean_path, "r", encoding="utf-8") as f:
        src = f.read()
    code_only = strip_lean_comments(src)
    for pat, label in FORBIDDEN_LEAN:
        if re.search(pat, code_only):
            raise AssertionError(f"Forbidden Lean construct found: {label}")
    found = re.findall(r"(?m)^theorem\s+([a-zA-Z0-9_]+)\b", code_only)
    rec = _adr008_reconcile_theorems(
        repo_root, "AgentSafetyAndFallbackInvariants.lean", EXPECTED_THEOREMS, found
    )
    if not rec["ok"]:
        raise AssertionError(
            f"Theorem list mismatch: found={found}, missing_mandatory={rec['missing_mandatory']}, "
            f"unexpected={rec['unexpected']}, order_ok={rec['order_ok']}"
        )
    print(
        f"[PASS] lean_static_audit: {rec['found_count']}/{rec['baseline_count']} theorems "
        f"(mandatory={rec['mandatory_count']}, removed_by_adr008={len(rec['removed_by_adr008'])}, "
        f"restored={len(rec['restored_after_adr008'])}), 0 imports, 0 sorry, 0 axioms"
    )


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
    with open(policy_path, "r", encoding="utf-8") as f:
        policy = json.load(f)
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
    audit_lean_file(os.path.join(here, "formal", "AgentSafetyAndFallbackInvariants.lean"), here)
    run_lake_build(here, require_lake=args.require_lake)
    audit_tco_policy(os.path.join(here, "config", "tco_stop_factor_policy_v64_3.json"))
    print("V64_3_AGENT_SAFETY_AND_FALLBACK_VERIFY_PASS")


if __name__ == "__main__":
    main()
