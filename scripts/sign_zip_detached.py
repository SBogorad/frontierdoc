#!/usr/bin/env python3
"""Detached Ed25519 signature & dual-key verification for FrontierDoc release ZIPs (V54.1-04).

Covers raw ZIP bytes without self-referential hashing inside build_attestation.json.
Supports single-signer signing, dual-signer co-signing (e.g. zed + droid), and key rotation.

Usage:
  python3 scripts/sign_zip_detached.py sign \
    --zip frontier_doc_open_enterprise_v54_3_0_russian_ui.zip \
    --version v54.3.0 --signer zed --key ~/.config/frontierdoc/zed_ed25519.pem \
    --out frontier_doc_open_enterprise_v54_3_0_russian_ui.zip.sig.json

  python3 scripts/sign_zip_detached.py co-sign \
    --zip frontier_doc_open_enterprise_v54_3_0_russian_ui.zip \
    --sig frontier_doc_open_enterprise_v54_3_0_russian_ui.zip.sig.json \
    --signer droid --key ~/.config/frontierdoc/droid_ed25519.pem

  python3 scripts/sign_zip_detached.py verify \
    --zip frontier_doc_open_enterprise_v54_3_0_russian_ui.zip \
    --sig frontier_doc_open_enterprise_v54_3_0_russian_ui.zip.sig.json \
    --keys config/agent_keys.json --min-signers 2
"""
from __future__ import annotations

import argparse
import base64
import hashlib
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_attestation import (  # noqa: E402
    SIGNATURE_ALG,
    AttestationError,
    find_signer,
    key_fingerprint,
    load_registry,
    public_key_from_private,
    sign_message,
    verify_signature,
)

SCHEMA_VERSION = "frontierdoc-detached-zip-sig-v1"


def sha256_and_size(path: Path) -> tuple[str, int]:
    h = hashlib.sha256()
    total = 0
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
            total += len(chunk)
    return h.hexdigest(), total


def canonical_envelope_payload(doc: dict) -> bytes:
    core = {
        "schema": doc["schema"],
        "version": doc["version"],
        "artifact_name": doc["artifact_name"],
        "artifact_bytes": doc["artifact_bytes"],
        "artifact_sha256": doc["artifact_sha256"],
    }
    return json.dumps(core, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")


def cmd_sign(args: argparse.Namespace) -> int:
    zip_path = Path(args.zip).resolve()
    key_path = Path(args.key).expanduser().resolve()
    out_path = Path(args.out).resolve() if args.out else Path(f"{zip_path}.sig.json")

    if not zip_path.is_file():
        print(f"ZIP_SIG_FAIL: archive not found: {zip_path}", file=sys.stderr)
        return 2

    digest, size = sha256_and_size(zip_path)
    envelope = {
        "schema": SCHEMA_VERSION,
        "version": args.version,
        "artifact_name": zip_path.name,
        "artifact_bytes": size,
        "artifact_sha256": digest,
        "signatures": [],
    }

    payload = canonical_envelope_payload(envelope)
    pub = public_key_from_private(key_path)
    sig = sign_message(payload, key_path)
    envelope["signatures"].append(
        {
            "signer_id": args.signer,
            "alg": SIGNATURE_ALG,
            "key_fingerprint": key_fingerprint(pub),
            "signed_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "signature_b64": base64.b64encode(sig).decode("ascii"),
        }
    )

    out_path.write_text(json.dumps(envelope, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(
        f"ZIP_SIG_CREATED: {out_path.name} signer={args.signer} "
        f"bytes={size} sha256={digest[:16]}... fp={key_fingerprint(pub)[:16]}..."
    )
    return 0


def cmd_cosign(args: argparse.Namespace) -> int:
    zip_path = Path(args.zip).resolve()
    sig_path = Path(args.sig).resolve()
    key_path = Path(args.key).expanduser().resolve()

    envelope = json.loads(sig_path.read_text(encoding="utf-8"))
    digest, size = sha256_and_size(zip_path)
    if envelope.get("artifact_sha256") != digest or envelope.get("artifact_bytes") != size:
        print("ZIP_SIG_FAIL: archive bytes/sha256 do not match existing signature envelope", file=sys.stderr)
        return 2

    existing_signers = {s.get("signer_id") for s in envelope.get("signatures", [])}
    if args.signer in existing_signers:
        print(f"ZIP_SIG_FAIL: signer '{args.signer}' already present in {sig_path.name}", file=sys.stderr)
        return 2

    payload = canonical_envelope_payload(envelope)
    pub = public_key_from_private(key_path)
    sig = sign_message(payload, key_path)
    envelope["signatures"].append(
        {
            "signer_id": args.signer,
            "alg": SIGNATURE_ALG,
            "key_fingerprint": key_fingerprint(pub),
            "signed_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "signature_b64": base64.b64encode(sig).decode("ascii"),
        }
    )

    sig_path.write_text(json.dumps(envelope, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(
        f"ZIP_SIG_COSIGNED: {sig_path.name} signer={args.signer} "
        f"total_signers={len(envelope['signatures'])}"
    )
    return 0


def verify_detached(zip_path: Path, sig_path: Path, keys_path: Path, min_signers: int = 1) -> tuple[bool, str]:
    if not zip_path.is_file():
        return False, f"archive not found: {zip_path}"
    if not sig_path.is_file():
        return False, f"signature file not found: {sig_path}"

    try:
        envelope = json.loads(sig_path.read_text(encoding="utf-8"))
    except Exception as exc:
        return False, f"invalid signature JSON: {exc}"

    if envelope.get("schema") != SCHEMA_VERSION:
        return False, f"unexpected schema: {envelope.get('schema')}"

    actual_sha, actual_size = sha256_and_size(zip_path)
    if actual_size != envelope.get("artifact_bytes"):
        return False, f"size mismatch: actual={actual_size} expected={envelope.get('artifact_bytes')}"
    if actual_sha != envelope.get("artifact_sha256"):
        return False, f"sha256 mismatch: actual={actual_sha[:16]}... expected={str(envelope.get('artifact_sha256'))[:16]}..."

    sigs = envelope.get("signatures")
    if not isinstance(sigs, list) or len(sigs) < min_signers:
        return False, f"insufficient signatures: got {len(sigs) if isinstance(sigs, list) else 0}, need >= {min_signers}"

    try:
        registry = load_registry(keys_path)
    except Exception as exc:
        return False, f"failed to load key registry: {exc}"

    payload = canonical_envelope_payload(envelope)
    verified_signers: set[str] = set()

    for entry in sigs:
        signer_id = str(entry.get("signer_id") or "")
        if not signer_id or signer_id in verified_signers:
            return False, f"duplicate or empty signer_id: {signer_id!r}"
        if entry.get("alg") != SIGNATURE_ALG:
            return False, f"unsupported alg for {signer_id}: {entry.get('alg')}"
        try:
            reg_entry = find_signer(registry, signer_id)
        except AttestationError as exc:
            return False, f"untrusted signer {signer_id}: {exc}"

        if reg_entry.get("status") not in (None, "active"):
            return False, f"signer {signer_id} key status is not active: {reg_entry.get('status')}"

        pub_b64 = reg_entry.get("public_key_b64") or ""
        try:
            pub_bytes = base64.b64decode(pub_b64, validate=True)
            sig_bytes = base64.b64decode(str(entry.get("signature_b64") or ""), validate=True)
        except Exception as exc:
            return False, f"invalid base64 for {signer_id}: {exc}"

        if len(pub_bytes) != 32 or len(sig_bytes) != 64:
            return False, f"invalid key/signature length for {signer_id}"

        expected_fp = key_fingerprint(pub_bytes)
        if entry.get("key_fingerprint") != expected_fp:
            return False, f"key fingerprint mismatch for {signer_id}"

        if not verify_signature(pub_bytes, payload, sig_bytes):
            return False, f"Ed25519 signature verification failed for {signer_id}"

        verified_signers.add(signer_id)

    if len(verified_signers) < min_signers:
        return False, f"verified signers {len(verified_signers)} < required {min_signers}"

    return True, f"ZIP_SIG_OK signers={sorted(verified_signers)} bytes={actual_size} sha256={actual_sha[:16]}..."


def cmd_verify(args: argparse.Namespace) -> int:
    ok, msg = verify_detached(
        Path(args.zip).resolve(),
        Path(args.sig).resolve(),
        Path(args.keys).resolve(),
        min_signers=args.min_signers,
    )
    if ok:
        print(msg)
        return 0
    print(f"ZIP_SIG_FAIL: {msg}", file=sys.stderr)
    return 2


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Detached Ed25519 ZIP signature tool (V54.1-04)")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_sign = sub.add_parser("sign", help="Create a new detached ZIP signature")
    p_sign.add_argument("--zip", required=True)
    p_sign.add_argument("--version", required=True)
    p_sign.add_argument("--signer", required=True)
    p_sign.add_argument("--key", required=True)
    p_sign.add_argument("--out", default=None)
    p_sign.set_defaults(func=cmd_sign)

    p_co = sub.add_parser("co-sign", help="Add a second independent Ed25519 signature")
    p_co.add_argument("--zip", required=True)
    p_co.add_argument("--sig", required=True)
    p_co.add_argument("--signer", required=True)
    p_co.add_argument("--key", required=True)
    p_co.set_defaults(func=cmd_cosign)

    p_ver = sub.add_parser("verify", help="Verify detached ZIP signature(s)")
    p_ver.add_argument("--zip", required=True)
    p_ver.add_argument("--sig", required=True)
    p_ver.add_argument("--keys", required=True)
    p_ver.add_argument("--min-signers", type=int, default=1)
    p_ver.set_defaults(func=cmd_verify)

    args = ap.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
