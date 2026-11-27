#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc v64.0.0 Showcase D.A.R.E. & Monte Carlo Bindings.
Works on both Nestor v1 (27 decrees) and upcoming v2 (with #37636).
"""

import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DARE_FILE = os.path.join(ROOT, "config", "imperial_showcase_dare_v64.json")

VALID_PROFILES = {
    "mps_overall", "tariffs", "land_expropriation", "staffing",
    "charter", "epoch_1881_1901", "epoch_1902_1913",
}
URN_RE = re.compile(r"^urn:pszri:[^:]+:\d{4}:[^#]+#sha256:[0-9a-f]{16,}$")
PII_RE = re.compile(r"(?:\+?7|8)[\s\-\(]*\d{3}[\s\-\)]*\d{3}[\s\-]*\d{2}[\s\-]*\d{2}|\b\d{4}\s?\d{6}\b")


def main() -> int:
    with open(DARE_FILE, "r", encoding="utf-8") as f:
        data = json.load(f)

    assert data["schema_version"] == "imperial_showcase_dare_v64"
    docs = data["documents"]
    assert len(docs) >= 25, f"Expected >= 25 showcase docs, got {len(docs)}"

    used_profiles = set()
    dare_total = 0
    for d in docs:
        assert d["year"] <= 1917, f"Post-1917 year in {d['pszri_number']}"
        assert URN_RE.match(d["source_ref"]), f"Invalid source_ref URN: {d['source_ref']}"
        assert d["graph_link_status"] == "candidate"
        pid = d["monte_carlo_profile_id"]
        assert pid in VALID_PROFILES, f"Invalid profile_id: {pid}"
        used_profiles.add(pid)
        mc = d["monte_carlo_binding"]
        assert mc["profile_id"] == pid
        pert = mc["pert_historical_paper"]
        assert 0 < pert["optimistic_days"] <= pert["most_likely_days"] <= pert["pessimistic_days"]

        kinds = {item["kind"] for item in d["dare_items"]}
        assert kinds == {"FACT", "CONVENTION", "UNKNOWN"}, f"Incomplete D.A.R.E. in {d['pszri_number']}"
        for item in d["dare_items"]:
            assert len(item["statement"].strip()) >= 15
            assert not PII_RE.search(item["statement"]), f"PII-like pattern in {d['pszri_number']}"
            assert item["source_ref"] == d["source_ref"]
            dare_total += 1

    assert len(used_profiles) >= 4, f"Expected diverse profile assignment, got only {used_profiles}"

    print(json.dumps({
        "status": "V64_SHOWCASE_DARE_VERIFY_PASS",
        "documents_verified": len(docs),
        "dare_items_verified": dare_total,
        "distinct_mc_profiles_used": sorted(used_profiles),
        "post_1917_count": 0,
        "pii_leaks": 0,
    }, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
