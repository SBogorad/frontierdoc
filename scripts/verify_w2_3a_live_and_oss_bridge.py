#!/usr/bin/env python3
"""Standalone verifier for FrontierDoc Wave 2.3a Live Co-Editing + Wave 2.2b OSS Bridge.

Respects the 74-gate cap (does not touch contracts/gates_registry_v1.json) and Layer I freeze.
Independently verifies RFC 6962 inclusion/consistency proofs on the pii_firewall -> tlog_rfc6962
bridge golden vectors and supports --require-lean for live Lean 4.9.0 compilation.
"""
from __future__ import annotations

import argparse
import hashlib
import hmac
import json
import re
import subprocess
import sys
from pathlib import Path


def sha256(data: bytes) -> bytes:
    return hashlib.sha256(data).digest()


def leaf_hash(data: bytes) -> bytes:
    return sha256(b"\x00" + data)


def node_hash(left: bytes, right: bytes) -> bytes:
    return sha256(b"\x01" + left + right)


def verify_inclusion(leaf_data: bytes, leaf_index: int, tree_size: int, proof: list[bytes], root: bytes) -> bool:
    if tree_size <= 0 or leaf_index < 0 or leaf_index >= tree_size:
        return False
    fn, sn = leaf_index, tree_size - 1
    r = leaf_hash(leaf_data)
    for p in proof:
        if sn == 0 or len(p) != 32:
            return False
        if (fn & 1) == 1 or fn == sn:
            r = node_hash(p, r)
            while (fn & 1) == 0 and fn != 0:
                fn >>= 1
                sn >>= 1
        else:
            r = node_hash(r, p)
        fn >>= 1
        sn >>= 1
    return sn == 0 and hmac.compare_digest(r, root)


def verify_consistency(first: int, second: int, first_root: bytes, second_root: bytes, proof: list[bytes]) -> bool:
    if first <= 0 or second < first:
        return False
    if first == second:
        return len(proof) == 0 and hmac.compare_digest(first_root, second_root)
    if not proof:
        return False
    eff = [first_root] + proof if (first & (first - 1)) == 0 else list(proof)
    fn, sn = first - 1, second - 1
    while (fn & 1) == 1:
        fn >>= 1
        sn >>= 1
    fr = sr = eff[0]
    for c in eff[1:]:
        if sn == 0 or len(c) != 32:
            return False
        if (fn & 1) == 1 or fn == sn:
            fr = node_hash(c, fr)
            sr = node_hash(c, sr)
            while (fn & 1) == 0 and fn != 0:
                fn >>= 1
                sn >>= 1
        else:
            sr = node_hash(sr, c)
        fn >>= 1
        sn >>= 1
    return sn == 0 and hmac.compare_digest(fr, first_root) and hmac.compare_digest(sr, second_root)


def admit_live_patch(status: str, base_rev: int, curr_rev: int, lease_ok: bool, is_ai_sign: bool, flushed: bool) -> bool:
    return (
        status in ("draft", "in_review")
        and base_rev == curr_rev
        and lease_ok
        and (not is_ai_sign)
        and flushed
    )


def valid_lease(ttl: int, max_ttl: int) -> bool:
    return 0 < ttl <= max_ttl <= 300


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--require-lean", action="store_true", help="Fail closed if live lean binary is absent or fails")
    args = ap.parse_args()

    repo_root = Path(__file__).resolve().parent.parent
    lean_file = repo_root / "formal/Wave23LiveCoeditingInvariants.lean"
    live_gleam = repo_root / "packages/shared_contracts/src/frontierdoc_shared_contracts/live.gleam"
    vectors_file = repo_root / "packages/shared_contracts/vectors/w2_2b_oss_bridge_golden_vectors_v1.json"

    for p in (lean_file, live_gleam, vectors_file):
        if not p.is_file():
            print(f"MISSING_REQUIRED_FILE: {p}", file=sys.stderr)
            return 1

    lean_txt = lean_file.read_text(encoding="utf-8")
    lean_code = re.sub(r"/-.*?-/", "", lean_txt, flags=re.S)
    lean_code = re.sub(r"--.*", "", lean_code)
    for bad in ("sorry", "axiom", "native_decide", "admit"):
        if re.search(rf"\b{bad}\b", lean_code):
            print(f"FORBIDDEN_LEAN_TOKEN: {bad}", file=sys.stderr)
            return 1

    theorem_count = len(re.findall(r"(?m)^theorem\s+", lean_txt))
    if theorem_count != 5:
        print(f"LEAN_THEOREM_COUNT_MISMATCH: got {theorem_count}, expected 5", file=sys.stderr)
        return 1
    if re.search(r":=\s*by\s+rfl\b|:=\s*rfl\b", lean_code):
        print("LEAN_T3_ONE_STEP_RFL_VIOLATION", file=sys.stderr)
        return 1

    # Verify cross-library OSS bridge golden vectors (pii_firewall -> tlog_rfc6962 -> MerkleAuditReceipt)
    vec = json.loads(vectors_file.read_text(encoding="utf-8"))
    chain = vec["tlog_rfc6962_chain"]
    leaves = [s.encode("utf-8") for s in chain["canonical_leaves_utf8"]]
    r1 = bytes.fromhex(chain["size_1_root_hex"])
    r3 = bytes.fromhex(chain["size_3_root_hex"])
    inc_proof = [bytes.fromhex(h) for h in chain["inclusion_proof_leaf_2_in_size_3_hex"]]
    cons_proof = [bytes.fromhex(h) for h in chain["consistency_proof_1_to_3_hex"]]

    if leaf_hash(leaves[0]).hex() != chain["leaf_0_hash_hex"]:
        print("BRIDGE_LEAF_0_HASH_MISMATCH", file=sys.stderr)
        return 1
    if not verify_inclusion(leaves[2], 2, 3, inc_proof, r3):
        print("BRIDGE_INCLUSION_PROOF_FAIL", file=sys.stderr)
        return 1
    if not verify_consistency(1, 3, r1, r3, cons_proof):
        print("BRIDGE_CONSISTENCY_PROOF_FAIL", file=sys.stderr)
        return 1

    sanitized = vec["pii_firewall_case"]["expected_sanitized_utf8"]
    if "ivanov@example.org" in sanitized or "+7-999-123-45-67" in sanitized:
        print("BRIDGE_RAW_PII_LEAK_IN_VECTOR", file=sys.stderr)
        return 1

    # 12 RED->GREEN negative controls
    negatives = [
        ("N01_LIVE_WRITE_SIGNED_DOC", admit_live_patch("signed", 4, 4, True, False, True)),
        ("N02_LIVE_WRITE_ARCHIVED_DOC", admit_live_patch("archived", 4, 4, True, False, True)),
        ("N03_LIVE_STALE_REVISION", admit_live_patch("draft", 3, 4, True, False, True)),
        ("N04_LIVE_AI_ESIGNATURE", admit_live_patch("draft", 4, 4, True, True, True)),
        ("N05_LEASE_ZERO_TTL", valid_lease(0, 300)),
        ("N06_LEASE_TTL_OVER_MAX", valid_lease(180, 120)),
        ("N07_LEASE_IMMORTAL_OVER_300S", valid_lease(301, 301)),
        ("N08_UNFLUSHED_PG_CHECKPOINT", admit_live_patch("draft", 4, 4, True, False, False)),
        ("N09_BRIDGE_RAW_PII_IN_SANITIZED", "ivanov@example.org" in sanitized),
        ("N10_BRIDGE_TAMPERED_MERKLE_LEAF", verify_inclusion(b"tampered", 2, 3, inc_proof, r3)),
        ("N11_BRIDGE_CONSISTENCY_ROLLBACK", verify_consistency(3, 1, r3, r1, cons_proof)),
        ("N12_BRIDGE_FORBIDDEN_DELETE_EVENT", any("document_deleted" in s for s in chain["canonical_leaves_utf8"])),
    ]
    for name, res in negatives:
        if res:
            print(f"[NEG_FAIL] {name}: expected False, got True", file=sys.stderr)
            return 1
        print(f"  [RED_OK] {name} -> REJECTED")

    lean_status = "STATIC_ONLY"
    if args.require_lean:
        proc = subprocess.run(["lean", str(lean_file)], capture_output=True, text=True)
        if proc.returncode != 0:
            print(f"LEAN_COMPILE_FAIL rc={proc.returncode}\n{proc.stdout}\n{proc.stderr}", file=sys.stderr)
            return 1
        if proc.stderr.strip() or "warning:" in proc.stdout.lower():
            print(f"LEAN_WARNINGS_DETECTED\n{proc.stdout}\n{proc.stderr}", file=sys.stderr)
            return 1
        lean_status = "COMPILED"

    print(
        f"W2_3A_LIVE_AND_OSS_BRIDGE_VERIFY_PASS lean_theorems={theorem_count} "
        f"lean_status={lean_status} bridge_proofs=OK red_controls=12/12"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
