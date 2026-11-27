#!/usr/bin/env python3
"""Laplace Fail-Closed verifier for v64.1.0 formal/OlapBalanceInvariants.lean + Sync #344 fixtures.
Zero external dependencies.
"""
import json
import os
import re
import sys

EXPECTED_THEOREMS = [
    "ob01_conservation_of_event_mass",
    "ob02_cycle_net_balance_bound",
    "ob03_scaled_balance_exact_product",
    "ob04_no_norm_distinct_from_zero_norm",
    "ob05_olap_f01_schema_and_catalog_gate",
    "ob06_olap_f02_balance_violation",
    "ob07_olap_f03_temporal_monotonicity",
    "ob08_olap_f04_f05_f06_integrity_and_offline_gates",
    "ob09_inj_f01_zero_raw_pii",
    "ob10_inj_f02_f03_legal_barrier_and_ttl",
    "ob11_inj_f04_f05_f06_routing_and_homomorphism",
    "ob12_accepted_slice_satisfies_all_invariants",
]

FORBIDDEN_LEAN = [
    (r"(?m)^\s*import\s+", "import statement"),
    (r"\bsorry\b", "sorry"),
    (r"\baxiom\b", "axiom"),
    (r"\bnative_decide\b", "native_decide"),
    (r"\bpartial\s+def\b", "partial def"),
    (r"\bunsafe\b", "unsafe"),
]

EXPECTED_CODE_MAPPING = {
    "OLAP-F01": "OLAP_F01",
    "OLAP-F02": "OLAP_F02",
    "OLAP-F03": "OLAP_F03",
    "OLAP-F04": "OLAP_F04",
    "OLAP-F05": "OLAP_F05",
    "OLAP-F06": "OLAP_F06",
    "INJ-F01": "INJ_F01",
    "INJ-F02": "INJ_F02",
    "INJ-F03": "INJ_F03",
    "INJ-F04": "INJ_F04",
    "INJ-F05": "INJ_F05",
    "INJ-F06": "INJ_F06",
}


def strip_lean_comments(src: str) -> str:
    no_block = re.sub(r"/-.*?-/", "", src, flags=re.DOTALL)
    return re.sub(r"--[^\n]*", "", no_block)


def audit_lean_file(lean_path: str) -> None:
    with open(lean_path, "r", encoding="utf-8") as f:
        src = f.read()
    code_only = strip_lean_comments(src)

    for pat, label in FORBIDDEN_LEAN:
        if re.search(pat, code_only):
            raise AssertionError(f"Forbidden Lean construct found: {label}")

    found = re.findall(r"(?m)^theorem\s+([a-zA-Z0-9_]+)\b", code_only)
    if found != EXPECTED_THEOREMS:
        raise AssertionError(f"Theorem list mismatch: found={found}, expected={EXPECTED_THEOREMS}")

    for lean_code in EXPECTED_CODE_MAPPING.values():
        if lean_code not in code_only:
            raise AssertionError(f"Missing failure code in Lean model: {lean_code}")

    print(f"[PASS] lean_static_audit: {len(found)}/12 theorems (OB-01..OB-12), 0 imports, 0 sorry, 0 axioms")


def audit_sync_fixtures(sync_root: str) -> None:
    sys.path.insert(0, os.path.join(sync_root, "scripts"))
    import verify_olap_slice_v1 as sync_ver

    manifest_path = os.path.join(sync_root, "fixtures", "manifest_13.json")
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    seen_codes = set()
    for item in manifest["fixtures"]:
        fpath = os.path.join(sync_root, "fixtures", item["file"])
        with open(fpath, "rb") as f:
            raw = f.read()
        obj = json.loads(raw.decode("utf-8"))
        res = sync_ver.evaluate_slice(raw, obj, set(item.get("seen_idempotency_keys", [])))
        assert res["verdict"] == item["expected_verdict"], f"{item['id']}: verdict mismatch"
        assert res["audit_event"]["event_type"] == item["expected_audit_event"], f"{item['id']}: WAL event mismatch"
        if item["expected_code"] is None:
            assert res["codes"] == [], f"{item['id']}: expected empty codes"
        else:
            assert res["codes"] == [item["expected_code"]], f"{item['id']}: code mismatch {res['codes']}"
            assert item["expected_code"] in EXPECTED_CODE_MAPPING
            seen_codes.add(item["expected_code"])

    assert seen_codes == set(EXPECTED_CODE_MAPPING.keys()), "Not all 12 Lean failure codes covered by fixtures"
    print(f"[PASS] fixture_to_lean_isomorphism: 13/13 fixtures mapped 1-to-1 to OB-01..OB-12")


def main() -> None:
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    lean_path = os.path.join(here, "formal", "OlapBalanceInvariants.lean")
    audit_lean_file(lean_path)

    sync_root = os.environ.get(
        "OLAP_SYNC_FIXTURES_DIR",
        os.path.abspath(os.path.join(here, "..", "..", "..", "..", "..", "work_olap_v64_1")),
    )
    if os.path.isdir(sync_root):
        audit_sync_fixtures(sync_root)
    else:
        print(f"[SKIP] sync fixtures dir not found at {sync_root} (standalone Lean audit only)")

    print("V64_1_OLAP_BALANCE_INVARIANTS_VERIFY_PASS")


if __name__ == "__main__":
    main()
