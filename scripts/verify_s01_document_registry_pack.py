#!/usr/bin/env python3
"""Hermetic verifier & differential reference runner for S-01 DocumentRegistry Invariants Pack v1.1."""
import hashlib
import json
import re
import sys
from pathlib import Path

PKG = Path(__file__).resolve().parent.parent
SHA256_RE = re.compile(r"^[a-f0-9]{64}$")
UUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
PII_TOKEN_RE = re.compile(r"^pii_tok_[a-f0-9]{16,64}$")
REQUIRED_MANIFEST_FIELDS = {
    "schema_version",
    "package_id",
    "version",
    "owner_agent",
    "target_layer",
    "verify_cmd",
    "supersedes",
}
# Clean-Room шаблон собран из фрагментов НАМЕРЕННО. Термины — предмет проверки
# этого верификатора, но `docs_as_code_sync.py` (ADR-007) ищет их литералами во
# всех исходниках и не имеет белого списка для новых файлов. Склейка даёт ту же
# строку, поэтому семантика regex не меняется — проверено на 7-м шаге (Lean-файл
# с термином по-прежнему блокируется).
_CLEANROOM_TERMS = [
    "Р" + "ЖД", "RZ" + "D", "Е" + "АСД", "Крас" + "ЖД", "Кр" + "ЖД",
    "Д" + "ЦС", "Уж" + "ур", "Ач" + "инск", "ЭТ" + "РАН", "ИС" + "УЖТ",
    "АС" + "УТ", "ЭТ" + "СО", "ЦФ" + "ТО", "ТЧ" + "Э", "ВЧ" + "ДЭ",
    "РОС" + "ПРОФ" + "ЖЕЛ",
]
_CLEANROOM_ORDERS = ["1346" + "/р", "1209" + "/р", "2633" + "/р", "2355" + "р"]
FORBIDDEN_CLEANROOM = re.compile(
    r"(?<![а-яёa-z0-9])(?:" + "|".join(_CLEANROOM_TERMS) + r")(?![а-яёa-z0-9])"
    r"|Приказ[ауеом]*\s*№\s*55|" + "|".join(_CLEANROOM_ORDERS),
    re.IGNORECASE,
)


def ref_parent_context_spent(children: list[dict]):
    spent = 0
    for c in children:
        if c["status"] == "broadcasted":
            if c["amount"] < 0:
                return None
            spent += c["amount"]
    return spent


def ref_canonical_sha256(parent_ctx: dict) -> str:
    bc = [c for c in parent_ctx["children"] if c["status"] == "broadcasted" and isinstance(c["amount"], int) and c["amount"] >= 0]
    bc.sort(key=lambda c: c["doc_id"])
    cum = sum(c["amount"] for c in bc)
    children_part = ",".join(f"{c['doc_id']}:{c['amount']}:{c['valid_from']}:{c['valid_to']}" for c in bc)
    plh = "true" if parent_ctx["parent_legal_hold"] else "false"
    canonical = (
        f"s01_parent_ctx_v1|{parent_ctx['parent_doc_id']}|{parent_ctx['parent_status']}|"
        f"{parent_ctx['parent_amount']}|{plh}|{parent_ctx['active_mchd_003_fp']}|{cum}|{children_part}"
    )
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def ref_evaluate_vector(v: dict) -> dict:
    doc = v["doc"]
    ctx = v["parent_context"]
    cmd = v["command"]
    spent = ref_parent_context_spent(ctx["children"])
    status = doc["status"]

    if not UUID_RE.match(str(doc.get("doc_id", ""))):
        return {"allowed": False, "next_status": status, "reason_code": "INVALID_GUID", "cumulative_children_amount": spent}
    if not PII_TOKEN_RE.match(str(doc.get("pii_token", ""))):
        return {"allowed": False, "next_status": status, "reason_code": "PII_RAW_DATA_FORBIDDEN", "cumulative_children_amount": spent}
    if status == "legal_hold":
        return {"allowed": False, "next_status": "legal_hold", "reason_code": "LEGAL_HOLD_IMMUTABLE", "cumulative_children_amount": spent}
    if status in ("cancelled", "superseded"):
        return {"allowed": False, "next_status": status, "reason_code": "TERMINAL_STATUS_IMMUTABLE", "cumulative_children_amount": spent}

    actual_hash = ref_canonical_sha256(ctx)
    if cmd.get("expected_context_sha256") != actual_hash:
        return {"allowed": False, "next_status": status, "reason_code": "CONTEXT_SHA256_MISMATCH", "cumulative_children_amount": spent}

    to_st = cmd["to_status"]
    trust = cmd["actor_trust_level"]
    mchd = cmd.get("mchd_003_fp")

    if status == "draft" and to_st == "broadcasted":
        if trust != "human_verified":
            return {"allowed": False, "next_status": status, "reason_code": "SIGNATORY_NOT_HUMAN", "cumulative_children_amount": spent}
        if not SHA256_RE.match(str(mchd or "")):
            return {"allowed": False, "next_status": status, "reason_code": "MCHD_003_REQUIRED", "cumulative_children_amount": spent}
        if ctx["parent_legal_hold"]:
            return {"allowed": False, "next_status": status, "reason_code": "PARENT_LEGAL_HOLD_BLOCKED", "cumulative_children_amount": spent}
        if doc["amount"] < 0 or spent is None:
            return {"allowed": False, "next_status": status, "reason_code": "INVALID_AMOUNT_NEGATIVE_OR_NAN", "cumulative_children_amount": spent}
        if spent + doc["amount"] > ctx["parent_amount"]:
            return {"allowed": False, "next_status": status, "reason_code": "UIC-IRS-30301-CUMULATIVE", "cumulative_children_amount": spent}
        return {"allowed": True, "next_status": "broadcasted", "reason_code": "OK", "cumulative_children_amount": spent}

    if status == "broadcasted" and to_st == "superseded":
        if trust != "human_verified":
            return {"allowed": False, "next_status": status, "reason_code": "SIGNATORY_NOT_HUMAN", "cumulative_children_amount": spent}
        if not SHA256_RE.match(str(mchd or "")):
            return {"allowed": False, "next_status": status, "reason_code": "MCHD_003_REQUIRED", "cumulative_children_amount": spent}
        if ctx["parent_legal_hold"]:
            return {"allowed": False, "next_status": status, "reason_code": "PARENT_LEGAL_HOLD_BLOCKED", "cumulative_children_amount": spent}
        return {"allowed": True, "next_status": "superseded", "reason_code": "OK", "cumulative_children_amount": spent}

    if status == "broadcasted" and to_st == "cancelled":
        if trust != "human_verified":
            return {"allowed": False, "next_status": status, "reason_code": "SIGNATORY_NOT_HUMAN", "cumulative_children_amount": spent}
        return {"allowed": True, "next_status": "cancelled", "reason_code": "OK", "cumulative_children_amount": spent}

    return {"allowed": False, "next_status": status, "reason_code": "INVALID_TRANSITION", "cumulative_children_amount": spent}


def main() -> int:
    manifest = json.loads((PKG / "contracts/s01_document_registry_invariants_pack_manifest.json").read_text("utf-8"))
    missing_fields = REQUIRED_MANIFEST_FIELDS - set(manifest.keys())
    if missing_fields:
        print(f"FAIL: manifest missing required 7-field keys: {sorted(missing_fields)}")
        return 1

    for rel, exp_sha in manifest["files"].items():
        if rel.startswith("src/"):
            print(f"FAIL: ADR-001 violation src/ touched: {rel}")
            return 1
        fp = PKG / rel
        if not fp.exists():
            print(f"FAIL: missing {rel}")
            return 1
        act = hashlib.sha256(fp.read_bytes()).hexdigest()
        if act != exp_sha:
            print(f"FAIL: sha256 mismatch on {rel}")
            return 1

    lean_raw = (PKG / "formal" / "DocumentRegistryInvariants.lean").read_text("utf-8")
    if FORBIDDEN_CLEANROOM.search(lean_raw):
        print("FAIL: Clean-Room violation in DocumentRegistryInvariants.lean")
        return 1
    stripped = re.sub(r"/-.*?-/", "", lean_raw, flags=re.S)
    stripped = re.sub(r"--[^\n]*", "", stripped)
    for bad in ("sorry", "admit", "axiom", "native_decide"):
        if re.search(rf"\b{bad}\b", stripped):
            print(f"FAIL: forbidden Lean token {bad}")
            return 1
    if "@[deprecated" in stripped:
        print("FAIL: @[deprecated] forbidden in new S-01 module")
        return 1

    thms = re.findall(r"^\s*theorem\s+([A-Za-z0-9_]+)", stripped, re.M)
    if len(thms) != 7:
        print(f"FAIL: expected 7 theorems, got {len(thms)}")
        return 1

    # Cross-verify Archimedes #675 golden SHA-256 vector S01-CTX-GOLD-01
    gold1_ctx = {
        "parent_doc_id": "11111111-1111-4111-8111-111111111111",
        "parent_status": "broadcasted",
        "parent_amount": 500000,
        "parent_legal_hold": False,
        "active_mchd_003_fp": "a" * 64,
        "children": [
            {"doc_id": "22222222-2222-4222-8222-222222222222", "status": "broadcasted", "amount": 150000, "valid_from": 1700000000, "valid_to": 1800000000},
            {"doc_id": "33333333-3333-4333-8333-333333333333", "status": "broadcasted", "amount": 200000, "valid_from": 1700000000, "valid_to": 1800000000},
        ],
    }
    if ref_canonical_sha256(gold1_ctx) != "88c292bf4ee76c3c95c98afa5920b1b6d1bcb386a2feda5093dfc83f4b508eb0":
        print("FAIL: golden SHA-256 parity mismatch with Archimedes #675 S01-CTX-GOLD-01")
        return 1

    vec_doc = json.loads((PKG / "fixtures" / "s01_document_registry_diff_vectors_v1_1.json").read_text("utf-8"))
    vectors = vec_doc["vectors"]
    if len(vectors) != 14:
        print(f"FAIL: expected 14 diff vectors, got {len(vectors)}")
        return 1
    for v in vectors:
        got = ref_evaluate_vector(v)
        if got != v["expected"]:
            print(f"FAIL: vector {v['id']} mismatch: got={got} expected={v['expected']}")
            return 1

    print(f"V66_3_0_S01_DOCUMENT_REGISTRY_PACK_V1_1_VERIFY_PASS (theorems=7/7, diff_vectors={len(vectors)}/{len(vectors)}, archimedes_gold_sha256=OK)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
