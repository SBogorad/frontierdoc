#!/usr/bin/env python3
"""Automated positive + negative test suite for scripts/sign_zip_detached.py (V54.1-04)."""
from __future__ import annotations

import base64
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

SCRIPTS_DIR = Path(__file__).resolve().parent
TOOL = SCRIPTS_DIR / "sign_zip_detached.py"


def make_keypair(directory: Path, name: str) -> tuple[Path, str]:
    priv = Ed25519PrivateKey.generate()
    pem = priv.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    pub_raw = priv.public_key().public_bytes(
        encoding=serialization.Encoding.Raw,
        format=serialization.PublicFormat.Raw,
    )
    key_path = directory / f"{name}.pem"
    key_path.write_bytes(pem)
    return key_path, base64.b64encode(pub_raw).decode("ascii")


def run_tool(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(TOOL), *args],
        capture_output=True,
        text=True,
    )


def main() -> int:
    sample_zip = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else None

    with tempfile.TemporaryDirectory(prefix="fdoc_zipsig_test_") as tmp_str:
        tmp = Path(tmp_str)
        zip_path = tmp / "release_sample.zip"
        if sample_zip and sample_zip.is_file():
            shutil.copy2(sample_zip, zip_path)
        else:
            zip_path.write_bytes(b"PK\x03\x04frontierdoc-test-archive-payload-v54.3.0")

        zed_key, zed_pub = make_keypair(tmp, "zed")
        droid_key, droid_pub = make_keypair(tmp, "droid")
        rogue_key, _ = make_keypair(tmp, "rogue")

        registry = {
            "agents": [
                {"agent_id": "zed", "alg": "ed25519", "status": "active", "public_key_b64": zed_pub},
                {"agent_id": "droid", "alg": "ed25519", "status": "active", "public_key_b64": droid_pub},
            ]
        }
        reg_path = tmp / "trusted_signers.json"
        reg_path.write_text(json.dumps(registry, indent=2), encoding="utf-8")
        sig_path = tmp / "release_sample.zip.sig.json"

        # 1. Positive single-key sign & verify
        r = run_tool("sign", "--zip", str(zip_path), "--version", "v54.3.0", "--signer", "zed", "--key", str(zed_key), "--out", str(sig_path))
        assert r.returncode == 0, f"sign failed: {r.stderr}"
        r = run_tool("verify", "--zip", str(zip_path), "--sig", str(sig_path), "--keys", str(reg_path), "--min-signers", "1")
        assert r.returncode == 0 and "ZIP_SIG_OK" in r.stdout, f"verify(1) failed: {r.stderr}"
        print("[PASS 1/6] Single-key Ed25519 detached ZIP sign + verify")

        # 2. Negative: require 2 signers when only 1 present
        r = run_tool("verify", "--zip", str(zip_path), "--sig", str(sig_path), "--keys", str(reg_path), "--min-signers", "2")
        assert r.returncode == 2, f"expected failure for min-signers=2 with 1 sig, got {r.returncode}"
        print("[PASS 2/6] Insufficient signers rejected (1 < 2)")

        # 3. Positive dual-key co-sign & verify (--min-signers 2)
        r = run_tool("co-sign", "--zip", str(zip_path), "--sig", str(sig_path), "--signer", "droid", "--key", str(droid_key))
        assert r.returncode == 0, f"co-sign failed: {r.stderr}"
        r = run_tool("verify", "--zip", str(zip_path), "--sig", str(sig_path), "--keys", str(reg_path), "--min-signers", "2")
        assert r.returncode == 0 and "ZIP_SIG_OK" in r.stdout, f"verify(2) failed: {r.stderr}"
        print("[PASS 3/6] Dual-key co-sign (zed + droid) + verify --min-signers 2")

        # 4. Negative: 1-byte tamper of ZIP archive
        tampered_zip = tmp / "tampered.zip"
        raw = bytearray(zip_path.read_bytes())
        raw[-1] ^= 0x01
        tampered_zip.write_bytes(bytes(raw))
        r = run_tool("verify", "--zip", str(tampered_zip), "--sig", str(sig_path), "--keys", str(reg_path), "--min-signers", "2")
        assert r.returncode == 2 and "sha256 mismatch" in r.stderr, f"1-byte tamper not caught: {r.stderr}"
        print("[PASS 4/6] 1-byte ZIP tamper caught (exit 2)")

        # 5. Negative: truncated ZIP archive
        trunc_zip = tmp / "truncated.zip"
        trunc_zip.write_bytes(zip_path.read_bytes()[:64])
        r = run_tool("verify", "--zip", str(trunc_zip), "--sig", str(sig_path), "--keys", str(reg_path), "--min-signers", "1")
        assert r.returncode == 2 and "size mismatch" in r.stderr, f"truncated ZIP not caught: {r.stderr}"
        print("[PASS 5/6] Truncated ZIP caught (exit 2)")

        # 6. Negative: untrusted / rogue signer key
        rogue_sig = tmp / "rogue.sig.json"
        r = run_tool("sign", "--zip", str(zip_path), "--version", "v54.3.0", "--signer", "rogue", "--key", str(rogue_key), "--out", str(rogue_sig))
        assert r.returncode == 0
        r = run_tool("verify", "--zip", str(zip_path), "--sig", str(rogue_sig), "--keys", str(reg_path), "--min-signers", "1")
        assert r.returncode == 2 and "untrusted signer" in r.stderr, f"rogue signer not caught: {r.stderr}"
        print("[PASS 6/6] Untrusted signer rejected (exit 2)")

    print("ALL_ZIP_SIGNATURE_TESTS_GREEN (6/6)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
