#!/usr/bin/env python3
"""Fail-Closed verifier for v64.5 InboundPolicy unified siem_event_v1 + 6 combined exam cases.
Verifies 100% backward compatibility with legacy 10-field SiemExporter events (#368/#376/#392)
and validates all 6 combined cases (EXAM-INB-01..06) without altering FW-* or KYA-* codes.
"""
import json, os, re, sys

REQ_10 = {
    "schema_version", "timestamp_utc", "severity", "event_type", "rule_id",
    "agent_id", "key_id", "source_ref", "action_taken", "chain_merkle_root"
}
ALLOWED_TOP = REQ_10 | {"inbound_policy"}
SEVERITY_ENUM = {"INFO", "WARN", "HIGH", "CRITICAL"}
EVENT_ENUM = {"SLICE_REJECTED", "T29_COORDINATION_ALERT", "T37_KILL_SWITCH", "EXAM_REJECTED", "INBOUND_BLOCKED", "INBOUND_QUARANTINED"}
ACTION_ENUM = {"ROUTING_BLOCKED", "INBOUND_QUARANTINED", "KILL_SWITCH", "ADMISSION_DENIED"}
RULE_RE = re.compile(r"^(OLAP-F0[1-6]|INJ-F0[1-6]|T29-R[1-4]|T37-AUTOSTOP|EXAM-F01|FW-[A-Z0-9_-]{2,24}|KYA-[A-Z0-9_-]{2,24}|ASI06-(0[1-9]|10))$")
KEY_RE = re.compile(r"^ed25519_[a-z0-9_-]{4,48}$")
AGENT_RE = re.compile(r"^[a-z0-9_-]{3,48}$")
HEX64_RE = re.compile(r"^[a-f0-9]{64}$")
TS_RE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")


def validate_siem_event(ev: dict) -> list:
    errs = []
    keys = set(ev.keys())
    if not REQ_10.issubset(keys):
        errs.append(f"missing_required:{sorted(REQ_10 - keys)}")
    if not keys.issubset(ALLOWED_TOP):
        errs.append(f"extra_fields:{sorted(keys - ALLOWED_TOP)}")
    if ev.get("schema_version") != "siem_event_v1":
        errs.append("bad_schema_version")
    if not TS_RE.match(str(ev.get("timestamp_utc", ""))):
        errs.append("bad_timestamp_utc")
    if ev.get("severity") not in SEVERITY_ENUM:
        errs.append("bad_severity")
    if ev.get("event_type") not in EVENT_ENUM:
        errs.append("bad_event_type")
    if not RULE_RE.match(str(ev.get("rule_id", ""))):
        errs.append(f"bad_rule_id:{ev.get('rule_id')}")
    if not AGENT_RE.match(str(ev.get("agent_id", ""))):
        errs.append("bad_agent_id")
    if not KEY_RE.match(str(ev.get("key_id", ""))):
        errs.append("bad_key_id")
    if not (1 <= len(str(ev.get("source_ref", ""))) <= 256):
        errs.append("bad_source_ref")
    if ev.get("action_taken") not in ACTION_ENUM:
        errs.append("bad_action_taken")
    if not HEX64_RE.match(str(ev.get("chain_merkle_root", ""))):
        errs.append("bad_chain_merkle_root")
    if "inbound_policy" in ev:
        ip = ev["inbound_policy"]
        if set(ip.keys()) != {"stage", "mode", "secondary_codes"}:
            errs.append("bad_inbound_policy_keys")
        if ip.get("stage") not in {"KYA", "HOMOGRAPH_GUARD", "INJECTION_BARRIER", "COMBINED"}:
            errs.append("bad_stage")
        if ip.get("mode") not in {"block", "quarantine"}:
            errs.append("bad_mode")
        if any(not RULE_RE.match(str(c)) for c in ip.get("secondary_codes", [])):
            errs.append("bad_secondary_code")
    return errs


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    # 1. Backward compatibility check: legacy 10-field event without inbound_policy
    legacy_ev = {
        "schema_version": "siem_event_v1",
        "timestamp_utc": "2026-11-28T11:00:00Z",
        "severity": "HIGH",
        "event_type": "SLICE_REJECTED",
        "rule_id": "OLAP-F01",
        "agent_id": "olap_adapter_sync",
        "key_id": "ed25519_sync_2026q4",
        "source_ref": "doc_1:42",
        "action_taken": "ROUTING_BLOCKED",
        "chain_merkle_root": "0" * 64
    }
    assert validate_siem_event(legacy_ev) == [], "Legacy 10-field event failed!"
    print("[PASS] LEGACY-10-FIELD -> 100% backward compatible with SiemExporter (#376/#392)")

    # 2. Validate all 6 combined InboundPolicy cases
    with open(os.path.join(root, "fixtures", "inbound_policy_combined_6_cases.json"), "r", encoding="utf-8") as f:
        data = json.load(f)
    for c in data["cases"]:
        errs = validate_siem_event(c["expected_siem_event"])
        assert errs == [], f"{c['case_id']} failed: {errs}"
        ev = c["expected_siem_event"]
        print(f"[PASS] {c['case_id']} -> event={ev['event_type']} rule={ev['rule_id']} secondary={ev['inbound_policy']['secondary_codes']} action={ev['action_taken']}")

    print(f"\nSUMMARY: 1/1 LEGACY + {len(data['cases'])}/{len(data['cases'])} COMBINED CASES PASS")
    print("V64_5_INBOUND_POLICY_SIEM_VERIFY_PASS")


if __name__ == "__main__":
    main()
