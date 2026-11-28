#!/usr/bin/env python3
"""Fail-Closed verifier for FrontierDoc Layer II olap_slice_v1 (v64.2.0).
Zero external dependencies. Enforces Rule 6.1 (1 condition = 1 code = 1 isolated test),
verifies agent_kya_v1 / dataset_passport_v1 / 3-class data_freshness_ttl bindings,
and emits SLICE_REJECTED audit records for every rejected slice.
"""
import hashlib
import json
import os
import re
import sys
import uuid
from datetime import datetime

NAMESPACE_OLAP = uuid.UUID("6ba7b810-9dad-11d1-80b4-00c04fd430c8")
MAX_PAYLOAD_BYTES = 16384
URN_SOURCE_RE = re.compile(r"^urn:[a-z0-9_-]+:[a-z0-9_-]+:[0-9]{4}:[a-zA-Z0-9_-]+(@[a-zA-Z0-9_-]+:[0-9]+)?(#sha256:[a-f0-9]{64})?$")
LOCAL_ARTIFACT_RE = re.compile(r"^urn:local:parquet:[a-zA-Z0-9_.-]+#sha256:[a-f0-9]{64}$")
EXTERNAL_URI_RE = re.compile(r"(https?://|ftp://|ws://|wss://)", re.IGNORECASE)
PII_TOKEN_RE = re.compile(r"^pii_hmac_[a-f0-9]{16,64}$")
SPONSOR_TOKEN_RE = re.compile(r"^usr_hmac_[a-f0-9]{16,64}$")
PROC_ID_RE = re.compile(r"^proc_[a-z0-9_]{3,48}$")
SEMVER_V_RE = re.compile(r"^v[0-9]+\.[0-9]+\.[0-9]+$")
HEX64_RE = re.compile(r"^[a-f0-9]{64}$")
SIG_B64_RE = re.compile(r"^[A-Za-z0-9+/]{86}==$")


def compute_slice_sha256(obj: dict) -> str:
    body = {k: v for k, v in obj.items() if k not in ("slice_sha256", "agent_kya")}
    canonical = json.dumps(body, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(canonical).hexdigest()


def evaluate_slice(raw_bytes: bytes, obj: dict, seen_keys: set) -> dict:
    codes = []

    # OLAP-F01: schema / direction / norm_catalog_version / unit / scale_factor / passport & freshness contract
    df = obj.get("data_freshness")
    df_bad = False
    if df is not None:
        fcls = df.get("freshness_class")
        fttl = df.get("data_freshness_ttl_sec")
        if fcls not in ("operational_slice", "normative_catalog", "historical_archive") or not isinstance(fttl, int):
            df_bad = True
        elif fcls == "operational_slice" and not (60 <= fttl <= 86400):
            df_bad = True
    if (
        obj.get("schema_version") != "olap_slice_v1"
        or obj.get("direction") != "ingest"
        or not isinstance(obj.get("norm_catalog_version"), str)
        or not SEMVER_V_RE.match(obj.get("norm_catalog_version", ""))
        or obj.get("unit") not in ("seconds", "minutes", "basis_points")
        or not isinstance(obj.get("scale_factor"), int)
        or obj.get("scale_factor", 0) < 1
        or ("dataset_passport_sha256" in obj and not HEX64_RE.match(str(obj["dataset_passport_sha256"])))
        or ("experiment_passport_sha256" in obj and not HEX64_RE.match(str(obj["experiment_passport_sha256"])))
        or df_bad
    ):
        codes.append("OLAP-F01")

    # OLAP-F02: Integer algebraic balance invariants + NO_NORM != ZERO_NORM
    m = obj.get("measures", {})
    nsc = obj.get("norm_status_counts", {})
    sf = obj.get("scale_factor", 1)
    all_int = all(isinstance(m.get(k), int) for k in (
        "normed_fact_total", "unnormed_fact_total", "full_fact_total",
        "gross_positive_excess", "gross_negative_savings", "cycle_net_balance", "scaled_net_balance"
    ))
    if (
        not all_int
        or (m["normed_fact_total"] + m["unnormed_fact_total"] != m["full_fact_total"])
        or (m["gross_positive_excess"] < 0 or m["gross_negative_savings"] > 0)
        or (m["gross_positive_excess"] + m["gross_negative_savings"] != m["cycle_net_balance"])
        or (abs(m["cycle_net_balance"]) > m["gross_positive_excess"] + abs(m["gross_negative_savings"]))
        or (m["cycle_net_balance"] * sf != m["scaled_net_balance"])
        or (nsc.get("no_norm_substituted_zero") is not False)
    ):
        codes.append("OLAP-F02")

    # OLAP-F03: Temporal monotonicity ts_start <= ts_end
    per = obj.get("period", {})
    try:
        t0 = datetime.fromisoformat(per["ts_start"].replace("Z", "+00:00"))
        t1 = datetime.fromisoformat(per["ts_end"].replace("Z", "+00:00"))
        if t0 > t1:
            codes.append("OLAP-F03")
    except Exception:
        codes.append("OLAP-F03")

    # OLAP-F04: Canonical URN source_ref + deterministic UUIDv5
    src_ref = obj.get("source_ref", "")
    op_id = obj.get("operation_id", "")
    sch_v = obj.get("schema_version", "")
    expected_uuid = f"urn:uuid:{uuid.uuid5(NAMESPACE_OLAP, f'{src_ref}|{op_id}|{sch_v}')}"
    if not isinstance(src_ref, str) or not URN_SOURCE_RE.match(src_ref) or obj.get("slice_id") != expected_uuid:
        codes.append("OLAP-F04")

    # OLAP-F05: Canonical SHA-256 integrity + KYA signed_payload_sha256 binding
    kya = obj.get("agent_kya")
    kya_hash_bad = False
    if kya is not None:
        if (
            kya.get("signature_alg") != "Ed25519"
            or kya.get("key_status") != "active"
            or not SIG_B64_RE.match(str(kya.get("signature_b64", "")))
            or kya.get("signed_payload_sha256") != obj.get("slice_sha256")
        ):
            kya_hash_bad = True
    if obj.get("slice_sha256") != compute_slice_sha256(obj) or kya_hash_bad:
        codes.append("OLAP-F05")

    # OLAP-F06: Size <= 16 KB & zero external network URIs in offline mode
    art_ref = obj.get("artifact_ref", "")
    raw_text = raw_bytes.decode("utf-8", errors="ignore")
    if len(raw_bytes) > MAX_PAYLOAD_BYTES or not LOCAL_ARTIFACT_RE.match(art_ref) or EXTERNAL_URI_RE.search(raw_text):
        codes.append("OLAP-F06")

    # INJ-F01: Zero raw PII in pii_tokens and agent_kya.human_sponsor_id
    pii_list = obj.get("pii_tokens", [])
    sponsor_bad = (kya is not None and not SPONSOR_TOKEN_RE.match(str(kya.get("human_sponsor_id", ""))))
    if not isinstance(pii_list, list) or any(not isinstance(tok, str) or not PII_TOKEN_RE.match(tok) for tok in pii_list) or sponsor_bad:
        codes.append("INJ-F01")

    # INJ-F02: Legal barrier (ORDER only, legal_effect=false, no auto NORMATIVE/LETTER)
    ri = obj.get("routing_intent", {})
    if ri.get("document_kind") != "ORDER" or ri.get("legal_effect") is not False or ri.get("origin_source") != "olap_adapter":
        codes.append("INJ-F02")

    # INJ-F03: Valid draft_ttl_sec (60..86400)
    ttl = ri.get("draft_ttl_sec")
    if not isinstance(ttl, int) or ttl < 60 or ttl > 86400:
        codes.append("INJ-F03")

    # INJ-F04: Valid drill_through_process_ids
    pids = obj.get("drill_through_process_ids", [])
    if not isinstance(pids, list) or len(pids) == 0 or any(not isinstance(p, str) or not PROC_ID_RE.match(p) for p in pids):
        codes.append("INJ-F04")

    # INJ-F05: Anti-storm idempotency_key cooldown check
    ikey = obj.get("idempotency_key", "")
    if not isinstance(ikey, str) or len(ikey) < 8 or ikey in seen_keys:
        codes.append("INJ-F05")

    # INJ-F06: ProcessGraph homomorphism policy (candidate only, frontier3_eligible=false, quota <= 50)
    obs = obj.get("candidate_observations", [])
    if (
        ri.get("frontier3_eligible") is not False
        or not isinstance(obs, list)
        or len(obs) == 0
        or len(obs) > 50
        or any(o.get("vertex_status") != "candidate" for o in obs)
    ):
        codes.append("INJ-F06")

    if not codes:
        return {
            "verdict": "ACCEPT",
            "codes": [],
            "audit_event": {
                "event_type": "SLICE_ACCEPTED",
                "slice_sha256": obj.get("slice_sha256"),
                "dataset_passport_sha256": obj.get("dataset_passport_sha256"),
                "experiment_passport_sha256": obj.get("experiment_passport_sha256"),
                "agent_key_id": kya.get("key_id") if kya else None,
                "source_ref": src_ref,
                "payload_bytes": len(raw_bytes)
            }
        }
    return {
        "verdict": "REJECT",
        "codes": codes,
        "audit_event": {
            "event_type": "SLICE_REJECTED",
            "failure_code": codes[0],
            "all_codes": codes,
            "first_offending_source_ref": src_ref,
            "routing_blocked": True
        }
    }


def main():
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    manifest_path = os.path.join(root, "fixtures", "manifest_13.json")
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    passed = 0
    for item in manifest["fixtures"]:
        fpath = os.path.join(root, "fixtures", item["file"])
        with open(fpath, "rb") as f:
            raw = f.read()
        obj = json.loads(raw.decode("utf-8"))
        seen = set(item.get("seen_idempotency_keys", []))
        res = evaluate_slice(raw, obj, seen)

        ok_verdict = res["verdict"] == item["expected_verdict"]
        ok_event = res["audit_event"]["event_type"] == item["expected_audit_event"]
        ok_code = (res["codes"] == []) if item["expected_code"] is None else (res["codes"] == [item["expected_code"]])

        status = "PASS" if (ok_verdict and ok_event and ok_code) else "FAIL"
        print(f"[{status}] {item['id']} ({item['file']}, {len(raw)} B) -> verdict={res['verdict']} codes={res['codes']} audit={res['audit_event']['event_type']}")
        if status == "PASS":
            passed += 1

    total = len(manifest["fixtures"])
    print(f"\nSUMMARY: {passed}/{total} PASS (Rule 6.1 strict single-code isolation + v64.2.0 KYA/Passport bindings verified)")
    if passed != total:
        sys.exit(1)
    print("V64_2_OLAP_SLICE_V1_VERIFY_PASS")


if __name__ == "__main__":
    main()
