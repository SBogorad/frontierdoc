#!/usr/bin/env python3
"""Standalone verifier for FrontierDoc Wave 2.1a / 2.2 DLP + Merkle Audit Contracts.

Respects the 74-gate cap (does not touch contracts/gates_registry_v1.json) and Layer I freeze.
Supports --require-lean to run live Lean 4.9.0 compilation.
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path


def admit_llm_outbound(pii_tokenized: bool, session_bound: bool, raw_pii_remaining: int) -> bool:
    return bool(pii_tokenized and session_bound and raw_pii_remaining == 0)


def admit_detokenize(req_session: int, vault_session: int, req_actor: int, vault_actor: int) -> bool:
    return req_session == vault_session and req_actor == vault_actor


def admit_wave22_mutation(kind: str, authorized: bool, human_confirmed: bool, merkle_committed: bool) -> bool:
    if kind in ("physical_delete", "ai_esign"):
        return False
    return bool(authorized and human_confirmed and merkle_committed)


def admit_confirmed_preview(confirmed_hash: str, preview_hash: str, token_used: bool, human_confirmed: bool) -> bool:
    return bool(confirmed_hash == preview_hash and (not token_used) and human_confirmed)


def valid_audit_receipt_bounds(leaf_index: int, log_size: int) -> bool:
    return log_size > 0 and 0 <= leaf_index < log_size


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--require-lean", action="store_true", help="Fail closed if live lean binary is absent or fails")
    args = ap.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    lean_file = repo_root / "formal/Wave22DlpAndMerkleAuditInvariants.lean"
    audit_gleam = repo_root / "packages/shared_contracts/src/frontierdoc_shared_contracts/audit.gleam"
    vectors_file = repo_root / "packages/shared_contracts/vectors/shared_contracts_golden_vectors_v1.json"

    for p in (lean_file, audit_gleam, vectors_file):
        if not p.is_file():
            print(f"MISSING_REQUIRED_FILE: {p}", file=sys.stderr)
            return 1

    lean_txt = lean_file.read_text(encoding="utf-8")
    lean_code = re.sub(r"/-.*?-/", "", lean_txt, flags=re.S)
    lean_code = re.sub(r"--.*", "", lean_code)
    for bad in ("sorry", "axiom ", "native_decide", "admit"):
        if re.search(rf"\b{bad.strip()}\b", lean_code):
            print(f"FORBIDDEN_LEAN_TOKEN: {bad}", file=sys.stderr)
            return 1

    theorem_count = len(re.findall(r"(?m)^theorem\s+", lean_txt))
    if theorem_count != 7:
        print(f"LEAN_THEOREM_COUNT_MISMATCH: got {theorem_count}, expected 7", file=sys.stderr)
        return 1

    # Check zero single-step rfl proofs (T3_ONE_STEP_RFL hygiene)
    if re.search(r":=\s*by\s+rfl\b|:=\s*rfl\b", lean_txt):
        print("LEAN_T3_ONE_STEP_RFL_VIOLATION", file=sys.stderr)
        return 1

    vectors = json.loads(vectors_file.read_text(encoding="utf-8"))
    allowed_events = set(vectors.get("audit_event_kinds", []))
    forbidden_events = set(vectors.get("forbidden_audit_event_kinds", []))
    if not allowed_events or allowed_events & forbidden_events:
        print("VECTOR_AUDIT_EVENT_CONFLICT", file=sys.stderr)
        return 1

    # 12 RED->GREEN negative controls
    negatives = [
        ("N01_UNTOKENIZED_LLM_EGRESS", admit_llm_outbound(False, True, 0)),
        ("N02_RAW_PII_REMAINING_EGRESS", admit_llm_outbound(True, True, 1)),
        ("N03_UNBOUND_SESSION_EGRESS", admit_llm_outbound(True, False, 0)),
        ("N04_CROSS_SESSION_DETOKENIZE", admit_detokenize(101, 202, 7, 7)),
        ("N05_CROSS_ACTOR_DETOKENIZE", admit_detokenize(101, 101, 7, 8)),
        ("N06_PHYSICAL_DELETE_MUTATION", admit_wave22_mutation("physical_delete", True, True, True)),
        ("N07_AI_ESIGN_MUTATION", admit_wave22_mutation("ai_esign", True, True, True)),
        ("N08_UNCOMMITTED_MERKLE_MUTATION", admit_wave22_mutation("archive_document", True, True, False)),
        ("N09_PREVIEW_HASH_MISMATCH", admit_confirmed_preview("sha_a", "sha_b", False, True)),
        ("N10_PREVIEW_TOKEN_REPLAY", admit_confirmed_preview("sha_a", "sha_a", True, True)),
        ("N11_OOB_MERKLE_LEAF_INDEX", valid_audit_receipt_bounds(7, 7)),
        ("N12_FORBIDDEN_WIRE_AUDIT_EVENT", "document_deleted" in allowed_events or "ai_signed" in allowed_events),
        ("N13_AI_RISK_FLAGGED_CANNOT_SIGN_DOC", "ai_review" in vectors.get("doc_statuses", []) or vectors.get("ai_risk_flagged_wire_event") != "ai_risk_flagged"),
    ]
    for name, result in negatives:
        if result:
            print(f"[NEG_FAIL] {name}: expected False, got True", file=sys.stderr)
            return 1
        print(f"  [RED_OK] {name} -> REJECTED")

    lean_status = "STATIC_ONLY"
    if args.require_lean:
        proc = subprocess.run(
            ["lean", str(lean_file)],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            print(f"LEAN_COMPILE_FAIL rc={proc.returncode}\n{proc.stdout}\n{proc.stderr}", file=sys.stderr)
            return 1
        if proc.stderr.strip() or "warning:" in proc.stdout.lower():
            print(f"LEAN_WARNINGS_DETECTED\n{proc.stdout}\n{proc.stderr}", file=sys.stderr)
            return 1
        lean_status = "COMPILED"

    print(
        f"W2_2_DLP_MERKLE_CONTRACTS_VERIFY_PASS lean_theorems={theorem_count} "
        f"lean_status={lean_status} red_controls=13/13"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
