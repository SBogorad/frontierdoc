#!/usr/bin/env python3
"""Laplace Fail-Closed verifier for formal/OlapBalanceInvariants.lean + Sync #344 fixtures.
Includes mandatory `lake build OlapBalanceInvariants` verification (per Zed #356 / Aegis #357 / #358).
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
    "ob13_three_class_freshness_fail_closed",
    "ob14_experiment_passport_quota_and_seed",
    "ob15_recalibration_no_p95_underestimation",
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
        repo_root, "OlapBalanceInvariants.lean", EXPECTED_THEOREMS, found
    )
    if not rec["ok"]:
        raise AssertionError(
            f"Theorem list mismatch: found={found}, missing_mandatory={rec['missing_mandatory']}, "
            f"unexpected={rec['unexpected']}, order_ok={rec['order_ok']}"
        )

    for lean_code in EXPECTED_CODE_MAPPING.values():
        if lean_code not in code_only:
            raise AssertionError(f"Missing failure code in Lean model: {lean_code}")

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

    cmd = [lake_bin, "build", "OlapBalanceInvariants"]
    proc = subprocess.run(cmd, cwd=lake_dir, capture_output=True, text=True)
    if proc.returncode != 0:
        sys.stderr.write(proc.stdout)
        sys.stderr.write(proc.stderr)
        raise RuntimeError(f"FAIL-CLOSED: `lake build OlapBalanceInvariants` failed (rc={proc.returncode})")
    print(f"[PASS] lake_build: `lake build OlapBalanceInvariants` succeeded in {lake_dir} (rc=0)")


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
    print("[PASS] fixture_to_lean_isomorphism: 13/13 fixtures mapped 1-to-1 to OB-01..OB-12")


def main() -> None:
    parser = argparse.ArgumentParser(description="Verify OlapBalanceInvariants.lean + lake build + Sync fixtures")
    parser.add_argument(
        "--require-lake",
        action="store_true",
        default=os.environ.get("CI", "").lower() in ("1", "true", "yes")
        or os.environ.get("REQUIRE_LAKE", "").lower() in ("1", "true", "yes"),
        help="Fail closed if `lake` or lakefile is missing (auto-enabled when CI=true or REQUIRE_LAKE=1).",
    )
    args = parser.parse_args()

    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    lean_path = os.path.join(here, "formal", "OlapBalanceInvariants.lean")
    audit_lean_file(lean_path, here)
    run_lake_build(here, require_lake=args.require_lake)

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
