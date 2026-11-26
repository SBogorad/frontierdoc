#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v62.0.0 MPS Monte Carlo Calibration pack."""
import json, os, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PROF_FILE = os.path.join(ROOT, "config", "mps_monte_carlo_profiles_v62.json")
REQUIRED = [
    "mps_overall", "tariffs", "land_expropriation", "staffing", "charter",
    "epoch_1881_1901", "epoch_1902_1913",
]

def main() -> int:
    with open(PROF_FILE, "r", encoding="utf-8") as f:
        data = json.load(f)
    assert data["schema_version"] == "mps_mc_profiles_v62"
    profs = data["profiles"]
    for k in REQUIRED:
        assert k in profs, f"Missing profile {k}"
        p = profs[k]
        assert p["sample_size_n"] >= 10, f"Sample too small for {k}: {p['sample_size_n']}"
        e = p["empirical_days"]
        assert 0 < e["min"] <= e["p10"] <= e["p25"] <= e["p50"] <= e["p75"] <= e["p90"] <= e["p95"] <= e["max"]
        pert = p["pert_historical_paper"]
        assert 0 < pert["optimistic_days"] <= pert["most_likely_days"] <= pert["pessimistic_days"]
        fd = p["pert_frontierdoc_assisted"]
        assert 0 < fd["optimistic_days"] <= fd["most_likely_days"] <= fd["pessimistic_days"]
        assert p["lognormal"]["sigma"] > 0

    g = data["crossref_graph_audit"]
    assert g["self_loops"] == 0
    assert g["clean_non_year_edges"] + g["year_range_false_targets_1800_1917"] == g["raw_edges"]

    print(json.dumps({
        "status": "V62_MC_CALIBRATION_VERIFY_PASS",
        "profiles_verified": len(REQUIRED),
        "verified_clean_records": data["source_corpus"]["verified_clean_records"],
        "excluded_artifacts": data["source_corpus"]["excluded_ocr_and_non_mps"],
        "clean_graph_edges": g["clean_non_year_edges"],
    }, indent=2, ensure_ascii=False))
    return 0

if __name__ == "__main__":
    sys.exit(main())
