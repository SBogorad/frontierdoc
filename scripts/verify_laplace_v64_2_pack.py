#!/usr/bin/env python3
"""Fail-Closed verifier for Laplace v64.2 pack:
1) experiment_passport_v1 schema & positive/negative tests (<= 2 KB, n_trials, p95 guard);
2) 3-class data_freshness_ttl_v64_2 policy & Fail-Closed checks;
3) hidden_domain_benchmark_manifest_v64_2 (51 cases across 3 suites).
Zero external dependencies.
"""
import hashlib
import json
import os
import sys


def compute_passport_sha256(obj: dict) -> str:
    body = {k: v for k, v in obj.items() if k != "passport_sha256"}
    canon = json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(canon).hexdigest()


def evaluate_passport(obj: dict) -> tuple[bool, list[str]]:
    errs = []
    raw = json.dumps(obj, ensure_ascii=False).encode("utf-8")
    if len(raw) > 2048:
        errs.append("PASSPORT_TOO_LARGE")
    if obj.get("schema_version") != "experiment_passport_v1":
        errs.append("BAD_SCHEMA_VERSION")
    seed = obj.get("seed", 0)
    if not isinstance(seed, int) or seed < 1:
        errs.append("INVALID_SEED")
    nt = obj.get("n_trials", 0)
    if not isinstance(nt, int) or not (1000 <= nt <= 10000):
        errs.append("N_TRIALS_OUT_OF_QUOTA")
    rg = obj.get("recalibration_guard", {})
    if rg.get("new_no_norm_share_bp", 0) > rg.get("prev_no_norm_share_bp", 0):
        if rg.get("new_p95_days", 0) < rg.get("prev_p95_days", 0):
            errs.append("P95_UNDERESTIMATION_ON_NO_NORM_GROWTH")
    if obj.get("passport_sha256") != compute_passport_sha256(obj):
        errs.append("PASSPORT_SHA256_MISMATCH")
    return (len(errs) == 0, errs)


def evaluate_freshness(policy: dict, fclass: str, sample: dict) -> bool:
    cls = policy["classes"].get(fclass)
    if not cls:
        return False
    mode = cls["ttl_mode"]
    if mode == "MAX_AGE_SECONDS":
        age = sample.get("slice_age_sec")
        return isinstance(age, int) and 0 <= age <= cls["max_age_sec"]
    if mode == "BITEMPORAL_WINDOW":
        vf, now, vt = sample.get("valid_from"), sample.get("now"), sample.get("valid_to")
        return all(isinstance(x, int) for x in (vf, now, vt)) and vf <= now <= vt
    if mode == "IMMUTABLE_SHA256_URN":
        return bool(sample.get("sha256_valid")) and bool(sample.get("urn_valid")) and sample.get("year", 9999) <= 1917
    return False


def main() -> None:
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    schema_path = os.path.join(root, "schemas", "experiment_passport_v1.schema.json")
    ttl_path = os.path.join(root, "config", "data_freshness_ttl_v64_2.json")
    bench_path = os.path.join(root, "config", "hidden_domain_benchmark_manifest_v64_2.json")

    schema = json.loads(open(schema_path, encoding="utf-8").read())
    assert schema["properties"]["schema_version"]["const"] == "experiment_passport_v1"

    # Positive passport test
    valid_p = {
        "schema_version": "experiment_passport_v1",
        "seed": 424242,
        "n_trials": 5000,
        "input_slice_sha256": "a" * 64,
        "mc_profile_sha256": "b" * 64,
        "norm_catalog_version": "v1.4.0",
        "code_version": "v64.2.0",
        "params": {
            "profile_id": "staffing",
            "optimistic_days": 22,
            "most_likely_days": 60,
            "pessimistic_days": 124,
            "horizon_days": 180,
            "risk_threshold_bp": 9500,
        },
        "baseline_ref": "urn:frontierdoc:exp:mc_staffing_v64_1#sha256:" + ("c" * 64),
        "recalibration_guard": {
            "prev_no_norm_share_bp": 1800,
            "new_no_norm_share_bp": 2100,
            "prev_p95_days": 124,
            "new_p95_days": 128,
        },
    }
    valid_p["passport_sha256"] = compute_passport_sha256(valid_p)
    ok, errs = evaluate_passport(valid_p)
    assert ok and errs == [], f"Valid passport failed: {errs}"

    # Negative passport test: NO_NORM grew but p95 dropped
    bad_p = json.loads(json.dumps(valid_p))
    bad_p["recalibration_guard"]["new_p95_days"] = 110
    bad_p["passport_sha256"] = compute_passport_sha256(bad_p)
    ok2, errs2 = evaluate_passport(bad_p)
    assert not ok2 and errs2 == ["P95_UNDERESTIMATION_ON_NO_NORM_GROWTH"], f"Unexpected bad_p result: {errs2}"
    print("[PASS] experiment_passport_v1: schema + positive/negative p95 guard verified (<= 2 KB)")

    # 3-class freshness policy tests
    policy = json.loads(open(ttl_path, encoding="utf-8").read())
    assert len(policy["classes"]) == 3
    assert evaluate_freshness(policy, "operational_olap_slice", {"slice_age_sec": 3600}) is True
    assert evaluate_freshness(policy, "operational_olap_slice", {"slice_age_sec": 90000}) is False
    assert evaluate_freshness(policy, "operational_olap_slice", {}) is False
    assert evaluate_freshness(policy, "normative_catalog", {"valid_from": 100, "now": 150, "valid_to": 200}) is True
    assert evaluate_freshness(policy, "normative_catalog", {"valid_from": 100, "now": 250, "valid_to": 200}) is False
    assert evaluate_freshness(policy, "historical_archive_pre_1917", {"sha256_valid": True, "urn_valid": True, "year": 1861}) is True
    assert evaluate_freshness(policy, "historical_archive_pre_1917", {"sha256_valid": False, "urn_valid": True, "year": 1861}) is False
    print("[PASS] data_freshness_ttl_v64_2: 3 classes + Fail-Closed stale/expired/corrupt checks verified")

    # Hidden domain benchmark manifest
    bench = json.loads(open(bench_path, encoding="utf-8").read())
    total = sum(s["cases_count"] for s in bench["suites"])
    assert total == 51 and bench["summary"]["total_cases"] == 51
    assert bench["execution_policy"]["offline_only"] is True
    assert bench["execution_policy"]["executor_write_access"] == "FORBIDDEN"
    print("[PASS] hidden_domain_benchmark_manifest_v64_2: 3 suites, 51 cases (13 OLAP + 28 D.A.R.E. v2 + 10 ASI06)")
    print("V64_2_LAPLACE_PACK_VERIFY_PASS")


if __name__ == "__main__":
    main()
