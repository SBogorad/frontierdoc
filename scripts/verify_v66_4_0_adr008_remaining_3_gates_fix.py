#!/usr/bin/env python3
"""Master verifier for frontierdoc_laplace_v66_4_0_adr008_remaining_3_gates_fix (v1.0.0).

Runs cleanly BOTH:
1. Standalone (inside unpacked ZIP): verifies manifest SHA-256, zero src/ and zero formal/*.lean touches,
   and runs unit + RED->GREEN negative mutation tests covering ADR-008 deletions AND post-ADR-008 restorations.
2. Inside the full FrontierDoc repo: also runs all 3 patched gates live against repo formal/*.lean & config/*.json.
"""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def load_module(path: Path, name: str):
    spec = importlib.util.spec_from_file_location(name, str(path))
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def check_manifest_and_boundaries() -> int:
    mpath = ROOT / "manifest.json"
    if not mpath.is_file():
        return 0
    manifest = json.loads(mpath.read_text(encoding="utf-8"))
    assert manifest["schema_version"] == "frontierdoc_pkg_manifest_v1"
    for entry in manifest["files"]:
        rel = entry["path"]
        assert not rel.startswith("src/"), f"ADR-001 violation: {rel}"
        assert not rel.startswith("formal/"), f"Lean files must not be modified: {rel}"
        p = ROOT / rel
        assert p.is_file(), f"Missing file in manifest: {rel}"
        actual_sha = hashlib.sha256(p.read_bytes()).hexdigest()
        assert actual_sha == entry["sha256"], f"SHA-256 mismatch for {rel}"
    return len(manifest["files"])


def run_reconciliation_and_mutation_tests() -> int:
    m_pg = load_module(ROOT / "scripts/verify_process_graph_and_exchange.py", "v_pg")
    m_olap = load_module(ROOT / "scripts/verify_olap_balance_invariants_v64_1.py", "v_olap")
    m_ag = load_module(ROOT / "scripts/verify_agent_safety_and_fallback_v64_3.py", "v_ag")

    with tempfile.TemporaryDirectory(prefix="adr008_3gates_test_") as td:
        contracts = Path(td) / "contracts"
        contracts.mkdir()
        manifest_data = {
            "violations": [
                # ProcessGraph: 12 -> 10
                {"file": "ProcessGraphAndProtocolInvariants.lean", "theorem": "pii_raw_data_strictly_forbidden"},
                {"file": "ProcessGraphAndProtocolInvariants.lean", "theorem": "graph_cannot_grant_mandate"},
                # OLAP: 15 -> 12 (without ob05, ob06, ob09)
                {"file": "OlapBalanceInvariants.lean", "theorem": "ob05_olap_f01_schema_and_catalog_gate"},
                {"file": "OlapBalanceInvariants.lean", "theorem": "ob06_olap_f02_balance_violation"},
                {"file": "OlapBalanceInvariants.lean", "theorem": "ob09_inj_f01_zero_raw_pii"},
                # AgentSafety: 8 -> 5 (without kya03, tbl02, mc01)
                {"file": "AgentSafetyAndFallbackInvariants.lean", "theorem": "kya03_agent_delegation_cannot_sign_or_reset_kill_switch"},
                {"file": "AgentSafetyAndFallbackInvariants.lean", "theorem": "tbl02_for_signature_folder_sound_and_complete"},
                {"file": "AgentSafetyAndFallbackInvariants.lean", "theorem": "mc01_p95_monotone_under_no_norm_growth"},
                # Restoration scenario (LegalBaselineInvariants style: 5 listed, 4 restored -> 15/16 present)
                {"file": "LegalBaselineInvariants.lean", "theorem": "lb01"},
                {"file": "LegalBaselineInvariants.lean", "theorem": "lb02"},
                {"file": "LegalBaselineInvariants.lean", "theorem": "lb03"},
                {"file": "LegalBaselineInvariants.lean", "theorem": "lb04"},
                {"file": "LegalBaselineInvariants.lean", "theorem": "lb05"},
            ]
        }
        (contracts / "adr008_deprecated_63_tautologies.json").write_text(
            json.dumps(manifest_data, indent=2), encoding="utf-8"
        )

        # Positive 1: ProcessGraph 10/12
        pg_found = [t for t in m_pg.EXPECTED_THEOREMS if t not in {"pii_raw_data_strictly_forbidden", "graph_cannot_grant_mandate"}]
        r_pg = m_pg._adr008_reconcile_theorems(td, "ProcessGraphAndProtocolInvariants.lean", m_pg.EXPECTED_THEOREMS, pg_found)
        assert r_pg["ok"] and r_pg["found_count"] == 10 and len(r_pg["removed_by_adr008"]) == 2

        # Positive 2: OLAP 12/15
        olap_found = [t for t in m_olap.EXPECTED_THEOREMS if not t.startswith(("ob05_", "ob06_", "ob09_"))]
        r_olap = m_olap._adr008_reconcile_theorems(td, "OlapBalanceInvariants.lean", m_olap.EXPECTED_THEOREMS, olap_found)
        assert r_olap["ok"] and r_olap["found_count"] == 12 and len(r_olap["removed_by_adr008"]) == 3

        # Positive 3: AgentSafety 5/8
        ag_found = [t for t in m_ag.EXPECTED_THEOREMS if not t.startswith(("kya03_", "tbl02_", "mc01_"))]
        r_ag = m_ag._adr008_reconcile_theorems(td, "AgentSafetyAndFallbackInvariants.lean", m_ag.EXPECTED_THEOREMS, ag_found)
        assert r_ag["ok"] and r_ag["found_count"] == 5 and len(r_ag["removed_by_adr008"]) == 3

        # Positive 4: Restoration scenario (base 16, 5 in manifest, 4 restored -> 15 found -> PASS!)
        lb_base = [f"lb{i:02d}" for i in range(1, 17)]
        lb_found = [t for t in lb_base if t != "lb05"]  # lb01..lb04 restored, lb05 stays removed
        r_lb = m_olap._adr008_reconcile_theorems(td, "LegalBaselineInvariants.lean", lb_base, lb_found)
        assert r_lb["ok"] and r_lb["found_count"] == 15 and len(r_lb["restored_after_adr008"]) == 4 and r_lb["removed_by_adr008"] == ["lb05"]

        # Negative Mutations (RED->GREEN):
        caught = 0
        # M1: Delete a mandatory (non-deprecated) theorem -> must FAIL
        r_m1 = m_olap._adr008_reconcile_theorems(td, "OlapBalanceInvariants.lean", m_olap.EXPECTED_THEOREMS, olap_found[:-1])
        assert not r_m1["ok"] and r_m1["missing_mandatory"] == ["ob15_recalibration_no_p95_underestimation"]
        caught += 1

        # M2: Inject unexpected theorem -> must FAIL
        r_m2 = m_ag._adr008_reconcile_theorems(td, "AgentSafetyAndFallbackInvariants.lean", m_ag.EXPECTED_THEOREMS, ag_found + ["sneaky_tautology"])
        assert not r_m2["ok"] and r_m2["unexpected"] == ["sneaky_tautology"]
        caught += 1

        # M3: Reorder theorems -> must FAIL
        r_m3 = m_pg._adr008_reconcile_theorems(td, "ProcessGraphAndProtocolInvariants.lean", m_pg.EXPECTED_THEOREMS, list(reversed(pg_found)))
        assert not r_m3["ok"] and not r_m3["order_ok"]
        caught += 1

        # M4: Missing manifest -> full baseline required (12/12, 15/15, 8/8), so 5/8 must FAIL
        r_m4 = m_ag._adr008_reconcile_theorems(str(Path(td) / "no_contracts"), "AgentSafetyAndFallbackInvariants.lean", m_ag.EXPECTED_THEOREMS, ag_found)
        assert not r_m4["ok"] and len(r_m4["missing_mandatory"]) == 3
        caught += 1

    return caught


def run_full_repo_gates_if_present() -> bool:
    targets = [
        ("formal/ProcessGraphAndProtocolInvariants.lean", "scripts/verify_process_graph_and_exchange.py"),
        ("formal/OlapBalanceInvariants.lean", "scripts/verify_olap_balance_invariants_v64_1.py"),
        ("formal/AgentSafetyAndFallbackInvariants.lean", "scripts/verify_agent_safety_and_fallback_v64_3.py"),
    ]
    if not all((ROOT / lean_rel).is_file() for lean_rel, _ in targets):
        print("[INFO] standalone mode: full repo formal/*.lean not present; skipped live repo gate run")
        return False
    for _, gate_rel in targets:
        res = subprocess.run([sys.executable, str(ROOT / gate_rel)], capture_output=True, text=True)
        if res.returncode != 0:
            print(f"FAIL {gate_rel}:\n{res.stdout}\n{res.stderr}", file=sys.stderr)
            raise AssertionError(f"Live gate failed: {gate_rel}")
    return True


def main() -> int:
    m_files = check_manifest_and_boundaries()
    muts = run_reconciliation_and_mutation_tests()
    full_repo = run_full_repo_gates_if_present()
    print(
        f"V66_4_0_ADR008_REMAINING_3_GATES_FIX_PASS manifest_files={m_files} "
        f"restoration_safe=True mutations_caught={muts}/4 full_repo_gates={full_repo}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
