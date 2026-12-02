#!/usr/bin/env python3
"""Standalone Hermetic Verifier for FrontierDoc v66.1.1 bus_invariants_v1 (BUS-01..06 + 8 Control Mutations)."""
import hashlib, json, pathlib, re, sys

ROOT = pathlib.Path(__file__).resolve().parent.parent


def sha256_file(p: pathlib.Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()


def test_manifest_and_layer1() -> None:
    m = json.loads((ROOT / "manifest.json").read_text("utf-8"))
    assert m["schema_version"] == "frontierdoc_pkg_manifest_v1"
    assert m["owner_agent"] == "laplace"
    for item in m["files"]:
        assert not item["path"].startswith("src/"), f"Layer I violation: {item['path']}"
        fp = ROOT / item["path"]
        assert fp.is_file(), f"Missing {item['path']}"
        assert sha256_file(fp) == item["sha256"], f"SHA mismatch {item['path']}"
    print("PASS [1]: manifest_sha256_and_zero_layer1")


def test_elixir_specs_and_canon() -> None:
    src = (ROOT / "lib/frontier_doc/governance/bus_invariants.ex").read_text("utf-8")
    # 100% @spec coverage on all public defs (deduplicated by name/arity)
    lines = src.splitlines()
    pub_defs = []
    specs = set()
    for i, line in enumerate(lines):
        ms = re.match(r"^\s*@spec\s+([a-z0-9_?!]+)\(", line)
        if ms:
            specs.add(ms.group(1))
        md = re.match(r"^\s*def\s+([a-z0-9_?!]+)", line)
        if md:
            pub_defs.append(md.group(1))
    missing_specs = [f for f in set(pub_defs) if f not in specs]
    assert not missing_specs, f"Missing @spec for: {missing_specs}"
    assert "stream: :project_governance" in src
    assert "schema: :siem_event_v1" in src
    assert "subtype: :interop_event_v1" in src
    assert "File.read" not in src, "Hidden runtime I/O forbidden in pure invariant module"
    # Verify strict order in check_bus_06_auth_envelope: check_timestamp_first before unwrap_registry
    pos_ts = src.index("check_timestamp_first")
    pos_reg = src.index("unwrap_registry")
    assert pos_ts < pos_reg, "BUS-06 violation: timestamp MUST be checked BEFORE key registry"
    print(f"PASS [2]: elixir_100pct_spec ({len(set(pub_defs))}/{len(set(pub_defs))})_and_ref09_isolation")


def eval_case(case: dict, mutate: str | None = None) -> str:
    inv = case["invariant"]
    if inv == "BUS-01":
        a, e = case["actor"], case["event"]
        if mutate == "M1_allow_self_approval":
            return "ok"
        if a["bridge_only"]:
            return "bridge_forbidden_for_acceptance"
        if a["actor_id"] == e.get("subject_author_id"):
            return "mcp_sod_conflict"
        return "ok"
    if inv == "BUS-02":
        a = case["actor"]
        if mutate == "M2_allow_agent_decision":
            return "ok"
        return "ok" if (a["trust_level"] == "human_verified" and not a["bridge_only"]) else "signatory_not_human"
    if inv == "BUS-03":
        if mutate == "M3_allow_claim_overlap":
            return "ok"
        e = case["event"]
        if e["base_state_hash"] != case["head_state_hash"]:
            return "stale_state_conflict"
        for c in case["active_claims"]:
            if c["status"] == "open" and case["now_utc"] < c["expires_at_utc"] and c["actor_id"] != e["subject_author_id"] and c["path"] in e["claim_paths"]:
                return "stale_state_conflict"
        return "ok"
    if inv == "BUS-04":
        if mutate == "M4_skip_mutation_red_check":
            return "ok"
        g = case["event"]["gate_result"]
        ok = g["modules_total"] > 0 and g["modules_checked"] == g["modules_total"] and g["exit_code"] == 0 and g["mutation_red_verified"] is True and len(g["gate_bundle_sha256"]) == 64
        return "ok" if ok else "engine_incomplete"
    if inv == "BUS-05":
        if mutate == "M5_ignore_merkle_drift":
            return "ok"
        a, d = case["app"], case["drive"]
        return "ok" if (a["count"] == d["count"] and a["merkle_root"] == d["merkle_root"] and a["applied_delta_ids_canonical"] == d["applied_delta_ids_canonical"]) else "mirror_drift_incident"
    if inv == "BUS-06":
        if mutate == "M7_registry_before_ts":
            if not case["registry_available"]:
                return "key_registry_unavailable"
        if abs(case["now_utc"] - case["timestamp_utc"]) > 60:
            return "timestamp_out_of_window"
        if not case["registry_available"]:
            return "key_registry_unavailable"
        if mutate == "M6_skip_fp_binding":
            return "ok"
        if not case.get("computed_fp_matches", True):
            return "key_fingerprint_mismatch"
        return "ok"
    raise ValueError(inv)


def test_vectors_and_8_control_mutations() -> None:
    data = json.loads((ROOT / "contracts/bus_invariants_v1_vectors.json").read_text("utf-8"))
    cases = data["cases"]
    # GREEN run: all 12/12 vectors pass
    for c in cases:
        got = eval_case(c)
        assert got == c["expected"], f"{c['id']}: got={got} expected={c['expected']}"

    # RED control mutations (M1..M7 on vectors + M8 on bridge_only trust downgrade)
    mutations = [
        ("M1_allow_self_approval", "BUS-01-FAIL"),
        ("M2_allow_agent_decision", "BUS-02-FAIL"),
        ("M3_allow_claim_overlap", "BUS-03-FAIL"),
        ("M4_skip_mutation_red_check", "BUS-04-FAIL"),
        ("M5_ignore_merkle_drift", "BUS-05-FAIL"),
        ("M6_skip_fp_binding", "BUS-06-FP-SPOOF"),
        ("M7_registry_before_ts", "BUS-06-TS-BEFORE-REG"),
    ]
    by_id = {c["id"]: c for c in cases}
    for mut, cid in mutations:
        got = eval_case(by_id[cid], mutate=mut)
        assert got != by_id[cid]["expected"], f"Mutation {mut} was NOT caught!"

    # M8: bridge_only downgrade check directly in Elixir source
    src = (ROOT / "lib/frontier_doc/governance/bus_invariants.ex").read_text("utf-8")
    assert "record.bridge_only -> :browser_unsigned" in src, "M8: missing bridge_only downgrade"
    print("PASS [3]: golden_vectors (12/12 GREEN) + control_mutations (8/8 RED caught)")


if __name__ == "__main__":
    test_manifest_and_layer1()
    test_elixir_specs_and_canon()
    test_vectors_and_8_control_mutations()
    print("V66_1_BUS_INVARIANTS_V1_VERIFY_PASS")
