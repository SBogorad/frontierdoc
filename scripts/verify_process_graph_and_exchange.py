#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v63.0.0 ProcessGraph + AgentExchange + Initiative (#270).
Tests every single failure code PR-F01..PR-F05 and PRT-F01..PRT-F06 individually (Rule 6.1).
Updated for ADR-008: name-based theorem reconciliation aware of deletions and restorations.
Zero external dependencies (Python 3 stdlib only).
"""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LEAN_FILE = os.path.join(ROOT, "formal", "ProcessGraphAndProtocolInvariants.lean")
POLICY_FILE = os.path.join(ROOT, "config", "process_graph_policy_v63.json")

EXPECTED_THEOREMS = [
    "vertex_confirmed_requires_two_anchors",
    "cycle_reentry_bounded_by_quota",
    "path_confidence_monotone_non_increasing",
    "cycle_reentry_no_confidence_gain",
    "pii_raw_data_strictly_forbidden",
    "graph_cannot_grant_mandate",
    "template_override_cannot_expand_allowlist",
    "technical_verdict_disjoint_from_resolution_signed",
    "atk05_09_self_review_forbidden",
    "mandate_revoked_triggers_kill_switch",
    "prt12_no_privilege_escalation",
    "agent_can_only_receive_order_without_legal_effect",
]

FORBIDDEN_TOKENS = ["so" + "rry", "ax" + "iom", "native_" + "decide", "ad" + "mit"]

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


def audit_lean() -> dict:
    with open(LEAN_FILE, "r", encoding="utf-8") as f:
        text = f.read()
    code_only = strip_lean_comments(text)
    theorems = re.findall(r"^theorem\s+([A-Za-z0-9_]+)", code_only, flags=re.M)
    imports = re.findall(r"^import\s+", code_only, flags=re.M)
    forbidden = [tok for tok in FORBIDDEN_TOKENS if re.search(rf"\b{tok}\b", code_only)]
    rec = _adr008_reconcile_theorems(
        ROOT, "ProcessGraphAndProtocolInvariants.lean", EXPECTED_THEOREMS, theorems
    )
    ok = rec["ok"] and len(imports) == 0 and len(forbidden) == 0
    return {
        "check": "lean_static_audit",
        "status": "PASS" if ok else "FAIL",
        "theorems": len(theorems),
        "mandatory_theorems": rec["mandatory_count"],
        "removed_by_adr008": rec["removed_by_adr008"],
        "restored_after_adr008": rec["restored_after_adr008"],
        "missing_mandatory": rec["missing_mandatory"],
        "unexpected": rec["unexpected"],
        "order_ok": rec["order_ok"],
        "imports": len(imports),
        "forbidden": forbidden,
    }


def validate_graph_vertex_promotion(v: dict) -> str:
    anchors = v.get("anchors", [])
    if len(anchors) < 2 or not v.get("human_owner_confirmed"):
        return "PR-F01"
    return "OK"


def validate_graph_edge(e: dict, policy: dict) -> str:
    if e.get("has_raw_pii"):
        return "PR-F02"
    if e.get("grant_mandate_from_graph") and not e.get("mandate_registry_verified"):
        return "PR-F03"
    max_hops = policy["graph_invariants"]["max_rework_hops"]
    if e.get("pass_index", 0) > max_hops:
        return "PR-F04"
    allowlist = set(policy["exchange_invariants"]["nav02_02_allowlist"])
    if e.get("action_template") and e["action_template"] not in allowlist:
        return "PR-F05"
    if e.get("ambiguous_template"):
        return "PR-F05"
    return "OK"


def validate_exchange_envelope(env: dict, policy: dict) -> str:
    sk = env.get("signatory_kind")
    le = bool(env.get("legal_effect"))
    at = env.get("artifact_type")
    if (sk == "agent" and (le or at == "RESOLUTION_SIGNED")) or (le and not env.get("mchd_ref")):
        return "PRT-F01"
    if env.get("recipient_kind") == "agent" and (env.get("document_kind") != "ORDER" or le):
        return "PRT-F01"
    snd = env.get("sender", {})
    rev = env.get("reviewer")
    if rev:
        if (rev.get("actor_id") == snd.get("actor_id")
                or rev.get("mandate_id") == snd.get("mandate_id")
                or rev.get("key_fingerprint") == snd.get("key_fingerprint")
                or (rev.get("model_family") and rev.get("model_family") == snd.get("model_family"))):
            return "PRT-F02"
    if env.get("mandate_status") == "revoked" or env.get("self_assigned"):
        return "PRT-F03"
    if env.get("redistributed") or env.get("has_raw_pii"):
        return "PRT-F04"
    if (env.get("pii_tokens") or env.get("cross_department") or env.get("risk_level") == "high") and not env.get("coordinator_id"):
        return "PRT-F04"
    mech = env.get("mechanism")
    if mech == "M1" and not env.get("provenance"):
        return "PRT-F05"
    if mech == "M3" and (env.get("confidence") is None or not env.get("assumptions")):
        return "PRT-F05"
    if mech == "M4" and not env.get("rollback_token"):
        return "PRT-F05"
    thr = policy["exchange_invariants"]["low_confidence_threshold"]
    if mech == "M8" and (env.get("risk_level") == "high" or (env.get("confidence", 1.0) < thr)) and not env.get("human_accepted"):
        return "PRT-F06"
    return "OK"


def audit_negative_matrix() -> dict:
    with open(POLICY_FILE, "r", encoding="utf-8") as f:
        policy = json.load(f)

    assert policy["schema_version"] == "process_graph_policy_v63"
    assert policy["monte_carlo_profiles_ref"] == "config/mps_monte_carlo_profiles_v62.json"
    assert policy["graph_invariants"]["layer1_frontier3_isolated"] is True

    # Single-condition negative tests for PR-F01..PR-F05
    assert validate_graph_vertex_promotion({"anchors": [{"norm": "3055"}], "human_owner_confirmed": True}) == "PR-F01"
    assert validate_graph_edge({"has_raw_pii": True}, policy) == "PR-F02"
    assert validate_graph_edge({"grant_mandate_from_graph": True, "mandate_registry_verified": False}, policy) == "PR-F03"
    assert validate_graph_edge({"pass_index": 4}, policy) == "PR-F04"
    assert validate_graph_edge({"action_template": "RESOLUTION_SIGNED"}, policy) == "PR-F05"

    # Single-condition negative tests for PRT-F01..PRT-F06 + #270
    assert validate_exchange_envelope({"signatory_kind": "agent", "artifact_type": "RESOLUTION_SIGNED"}, policy) == "PRT-F01"
    assert validate_exchange_envelope({"signatory_kind": "human_owner", "legal_effect": True, "mchd_ref": ""}, policy) == "PRT-F01"
    assert validate_exchange_envelope({"recipient_kind": "agent", "document_kind": "LETTER", "legal_effect": False}, policy) == "PRT-F01"
    assert validate_exchange_envelope({"recipient_kind": "agent", "document_kind": "NORMATIVE", "legal_effect": False}, policy) == "PRT-F01"
    assert validate_exchange_envelope({
        "sender": {"actor_id": "a1", "mandate_id": "m1", "key_fingerprint": "k1", "model_family": "f1"},
        "reviewer": {"actor_id": "a2", "mandate_id": "m2", "key_fingerprint": "k1", "model_family": "f2"},
    }, policy) == "PRT-F02"
    assert validate_exchange_envelope({"mandate_status": "revoked"}, policy) == "PRT-F03"
    assert validate_exchange_envelope({"pii_tokens": ["tok_1"], "coordinator_id": None}, policy) == "PRT-F04"
    assert validate_exchange_envelope({"mechanism": "M4", "rollback_token": None}, policy) == "PRT-F05"
    assert validate_exchange_envelope({"mechanism": "M8", "risk_level": "low", "confidence": 0.65, "human_accepted": False}, policy) == "PRT-F06"

    # Positive baselines
    assert validate_graph_vertex_promotion({"anchors": [{"norm": "3055"}, {"is": "mps"}], "human_owner_confirmed": True}) == "OK"
    assert validate_exchange_envelope({"recipient_kind": "agent", "document_kind": "ORDER", "legal_effect": False}, policy) == "OK"

    return {"check": "negative_and_positive_matrix", "status": "PASS", "codes_verified": 11}


def main() -> int:
    checks = [audit_lean(), audit_negative_matrix()]
    passed = all(c["status"] == "PASS" for c in checks)
    payload = {
        "status": "V63_PROCESS_GRAPH_AND_EXCHANGE_VERIFY_PASS" if passed else "V63_PROCESS_GRAPH_AND_EXCHANGE_VERIFY_FAIL",
        "checks": checks,
    }
    print(json.dumps(payload, indent=2, ensure_ascii=False))
    return 0 if passed else 1


if __name__ == "__main__":
    sys.exit(main())
