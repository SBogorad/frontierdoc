#!/usr/bin/env python3
"""Verifier for v66.4.0 ADR-008 Companion Lean & Gates Fix Pack (Laplace)."""
from __future__ import annotations
import hashlib, json, re, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
COMPANIONS = {
    "formal/WorkloadBalanceInvariants.lean": (1, "scripts/verify_workload_balancer_math.py"),
    "formal/SignalingAndDogfoodingInvariants.lean": (3, "scripts/verify_v57_signaling_and_dogfooding.py"),
    "formal/PreMeetingInvariants.lean": (4, "scripts/verify_pre_meeting_analyzer.py"),
    "formal/DeadlineRiskInvariants.lean": (6, "scripts/verify_deadline_risk_forecaster.py"),
    "formal/IaAndTabelInvariants.lean": (8, "scripts/verify_ia_and_tabel.py"),
    "formal/HistoricalCorpusInvariants.lean": (6, "scripts/verify_imperial_entity_miner.py"),
}
REMOVED_LEMMAS = {
    "transfer_conserves_total_workload",
    "rebalance_gap_strictly_decreases",
    "aging_priority_eliminates_starvation",
    "transfer_preserves_team_capacity",
    "p2p_mesh_peer_cap_bounded",
    "sfu_without_sframe_is_never_e2ee",
    "comment_author_kind_comes_solely_from_token",
    "zero_meeting_triggers_only_when_no_conflicts",
    "chronic_deferral_threshold_sound",
    "cascade_delay_non_decreasing",
    "ai_assistant_cannot_sign_legal_act",
    "repealed_act_cannot_authorize_order",
}

def main() -> int:
    # 1. If manifest.json exists at ROOT (standalone unpack), check native frontierdoc_pkg_manifest_v1
    mf = ROOT / "manifest.json"
    if mf.is_file():
        m = json.loads(mf.read_text("utf-8"))
        assert m.get("schema_version") == "frontierdoc_pkg_manifest_v1", "bad schema_version"
        assert isinstance(m.get("files"), list), "files must be list"
        for entry in m["files"]:
            rel = entry["path"]
            assert not rel.startswith("src/"), f"ADR-001 violation: {rel}"
            p = ROOT / rel
            assert p.is_file(), f"missing {rel}"
            assert hashlib.sha256(p.read_bytes()).hexdigest() == entry["sha256"], f"sha256 mismatch: {rel}"

    # 2. Audit all 6 Lean companion files
    for rel, (exp_count, _) in COMPANIONS.items():
        p = ROOT / rel
        assert p.is_file(), f"missing {rel}"
        raw = p.read_text("utf-8")
        stripped = re.sub(r"/-.*?-/", "", raw, flags=re.S)
        stripped = re.sub(r"--[^\n]*", "", stripped)
        for bad in ("sorry", "admit", "axiom", "native_decide"):
            assert not re.search(rf"\b{bad}\b", stripped), f"forbidden {bad} in {rel}"
        for dead in REMOVED_LEMMAS:
            assert not re.search(rf"\b{dead}\b", stripped), f"broken deleted lemma {dead} in {rel}"
        thms = re.findall(r"^\s*theorem\s+([A-Za-z0-9_]+)", stripped, re.M)
        assert len(thms) == exp_count, f"{rel}: expected {exp_count} theorems, got {len(thms)}"

    # 3. If running inside full repo (contracts/adr008_deprecated_63_tautologies.json exists), run all 6 gates + docs_as_code_sync
    full_repo = (ROOT / "contracts" / "adr008_deprecated_63_tautologies.json").is_file()
    if full_repo:
        for _, (_, sc) in COMPANIONS.items():
            r = subprocess.run([sys.executable, str(ROOT / sc)], cwd=ROOT, capture_output=True, text=True)
            assert r.returncode == 0, f"{sc} failed (rc={r.returncode}):\n{r.stdout}\n{r.stderr}"
        r_doc = subprocess.run([sys.executable, str(ROOT / "scripts/docs_as_code_sync.py")], cwd=ROOT, capture_output=True, text=True)
        assert r_doc.returncode == 0, f"docs_as_code_sync failed:\n{r_doc.stdout}\n{r_doc.stderr}"

    print(f"V66_4_0_ADR008_COMPANION_GATES_FIX_PASS (companions=6/6, theorems=28/28, broken_refs=0, full_repo_gates={full_repo})")
    return 0

if __name__ == "__main__":
    sys.exit(main())
