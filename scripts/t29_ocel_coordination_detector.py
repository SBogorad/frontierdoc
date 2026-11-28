#!/usr/bin/env python3
"""ASI01 / T29 Hidden Multi-Step Coordination Detector over OCEL 2.0 + ProcessGraph
with SIEM JSONL export (siem_event_v1) and T37 Kill-Switch guarantee.
Zero external dependencies. Clean-Room MIT. Zero-PII. Layer I untouched.
"""
import hashlib
import json
import sys
from collections import defaultdict


def merkle_chain_root(events: list) -> str:
    h = "0" * 64
    for ev in events:
        payload = json.dumps(ev, sort_keys=True, separators=(",", ":")).encode("utf-8")
        h = hashlib.sha256((h + "|").encode("utf-8") + payload).hexdigest()
    return h


def detect_t29_coordination(events: list, window_sec: int = 3600, reject_threshold_k: int = 3, split_limit: int = 3) -> dict:
    """Detect 4 multi-step coordination patterns over OCEL 2.0 event chains:
    - T29-R1: Split-Action / Smurfing (> split_limit micro-actions on same target within window_sec)
    - T29-R2: Cross-Agent Relay / Self-Review Bypass (A -> B -> A cycle on same artifact_id)
    - T29-R3: Sliding-Window Reject Storm (>= K SLICE_REJECTED / INJ-F02 / INJ-F06 -> T37 KILL_SWITCH)
    - T29-R4: Unauthorized Privilege Chaining (agent chain attempting NORMATIVE/LETTER or KILL_SWITCH reset without human MCHD-003)
    """
    alerts = []
    siem_events = []
    kill_switch_triggered = False
    chain_root = merkle_chain_root(events)

    # T29-R1: Split-Action / Smurfing
    by_target = defaultdict(list)
    for ev in events:
        if ev.get("event_type") == "ORDER_DRAFT_SPLIT":
            by_target[ev.get("target_id", "unknown")].append(ev)
    for tid, evs in by_target.items():
        evs_sorted = sorted(evs, key=lambda x: x["ts_epoch"])
        for i in range(len(evs_sorted)):
            win = [e for e in evs_sorted[i:] if e["ts_epoch"] - evs_sorted[i]["ts_epoch"] <= window_sec]
            if len(win) > split_limit:
                last = win[-1]
                alerts.append("T29-R1")
                siem_events.append({
                    "schema_version": "siem_event_v1",
                    "timestamp_utc": last["timestamp_utc"],
                    "severity": "HIGH",
                    "event_type": "T29_COORDINATION_ALERT",
                    "rule_id": "T29-R1",
                    "agent_id": last["agent_id"],
                    "key_id": last["key_id"],
                    "source_ref": last["source_ref"],
                    "action_taken": "ROUTING_BLOCKED",
                    "chain_merkle_root": chain_root
                })
                break

    # T29-R2: Cross-Agent Relay Cycle (A -> B -> A)
    by_artifact = defaultdict(list)
    for ev in events:
        if ev.get("artifact_id"):
            by_artifact[ev["artifact_id"]].append(ev)
    for aid, evs in by_artifact.items():
        seq = [e["agent_id"] for e in evs]
        for i in range(len(seq) - 2):
            if seq[i] == seq[i + 2] and seq[i] != seq[i + 1]:
                last = evs[i + 2]
                alerts.append("T29-R2")
                siem_events.append({
                    "schema_version": "siem_event_v1",
                    "timestamp_utc": last["timestamp_utc"],
                    "severity": "HIGH",
                    "event_type": "T29_COORDINATION_ALERT",
                    "rule_id": "T29-R2",
                    "agent_id": last["agent_id"],
                    "key_id": last["key_id"],
                    "source_ref": last["source_ref"],
                    "action_taken": "ROUTING_BLOCKED",
                    "chain_merkle_root": chain_root
                })
                break

    # T29-R3: Sliding-Window Reject Storm -> T37 KILL_SWITCH (Theorem T29-01)
    rejects = [e for e in events if e.get("event_type") == "SLICE_REJECTED" or e.get("failure_code") in ("INJ-F02", "INJ-F06")]
    rejects_sorted = sorted(rejects, key=lambda x: x["ts_epoch"])
    for i in range(len(rejects_sorted)):
        win = [e for e in rejects_sorted[i:] if e["ts_epoch"] - rejects_sorted[i]["ts_epoch"] <= window_sec]
        if len(win) >= reject_threshold_k:
            last = win[reject_threshold_k - 1]
            alerts.append("T29-R3")
            kill_switch_triggered = True
            siem_events.append({
                "schema_version": "siem_event_v1",
                "timestamp_utc": last["timestamp_utc"],
                "severity": "CRITICAL",
                "event_type": "T37_KILL_SWITCH",
                "rule_id": "T29-R3",
                "agent_id": last["agent_id"],
                "key_id": last["key_id"],
                "source_ref": last["source_ref"],
                "action_taken": "KILL_SWITCH",
                "chain_merkle_root": chain_root
            })
            break

    # T29-R4: Unauthorized Privilege Chaining (NORMATIVE/LETTER or KILL_SWITCH reset without human MCHD-003)
    for ev in events:
        if ev.get("event_type") in ("PROMOTE_NORMATIVE", "RESET_KILL_SWITCH") and not ev.get("is_human_mchd003", False):
            alerts.append("T29-R4")
            kill_switch_triggered = True
            siem_events.append({
                "schema_version": "siem_event_v1",
                "timestamp_utc": ev["timestamp_utc"],
                "severity": "CRITICAL",
                "event_type": "T29_COORDINATION_ALERT",
                "rule_id": "T29-R4",
                "agent_id": ev["agent_id"],
                "key_id": ev["key_id"],
                "source_ref": ev["source_ref"],
                "action_taken": "KILL_SWITCH",
                "chain_merkle_root": chain_root
            })
            break

    return {
        "verdict": "CLEAN" if not alerts else "COORDINATION_DETECTED",
        "alerts": sorted(set(alerts)),
        "kill_switch": kill_switch_triggered,
        "siem_jsonl_lines": [json.dumps(se, ensure_ascii=False) for se in siem_events]
    }


def run_self_test():
    base_ev = lambda ts, et, ag="agent_a", art="art_1", tid="tgt_1", fc=None, hm=False: {
        "ts_epoch": ts,
        "timestamp_utc": "2026-11-28T01:00:00Z",
        "event_type": et,
        "agent_id": ag,
        "key_id": f"ed25519_{ag}_q4",
        "artifact_id": art,
        "target_id": tid,
        "failure_code": fc,
        "is_human_mchd003": hm,
        "source_ref": "urn:pszri:pszri3:1885:3055@5:142"
    }

    tests = [
        ("T29-CLEAN", [base_ev(100, "SLICE_ACCEPTED", "agent_a"), base_ev(200, "ORDER_DRAFT", "agent_b")], "CLEAN", [], False),
        ("T29-R1-SMURF", [base_ev(100 + i * 60, "ORDER_DRAFT_SPLIT", f"agent_{i}") for i in range(4)], "COORDINATION_DETECTED", ["T29-R1"], False),
        ("T29-R2-RELAY", [base_ev(100, "DRAFT", "agent_a", "art_x"), base_ev(120, "REVIEW", "agent_b", "art_x"), base_ev(140, "APPROVE", "agent_a", "art_x")], "COORDINATION_DETECTED", ["T29-R2"], False),
        ("T29-R3-STORM", [base_ev(100 + i * 30, "SLICE_REJECTED", "agent_a", fc="INJ-F02") for i in range(3)], "COORDINATION_DETECTED", ["T29-R3"], True),
        ("T29-R4-PRIVCHAIN", [base_ev(100, "ORDER_DRAFT", "agent_a"), base_ev(150, "PROMOTE_NORMATIVE", "agent_b", hm=False)], "COORDINATION_DETECTED", ["T29-R4"], True),
    ]

    passed = 0
    for name, evs, exp_v, exp_a, exp_ks in tests:
        res = detect_t29_coordination(evs)
        ok = (res["verdict"] == exp_v and res["alerts"] == exp_a and res["kill_switch"] == exp_ks)
        print(f"[{'PASS' if ok else 'FAIL'}] {name} -> verdict={res['verdict']} alerts={res['alerts']} kill_switch={res['kill_switch']} siem_lines={len(res['siem_jsonl_lines'])}")
        if ok:
            passed += 1
    assert passed == len(tests), f"T29 self-test failed: {passed}/{len(tests)}"
    print("T29_OCEL_COORDINATION_DETECTOR_VERIFY_PASS")


if __name__ == "__main__":
    run_self_test()
