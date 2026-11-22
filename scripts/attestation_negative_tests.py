#!/usr/bin/env python3
"""Негативные тесты подписи build_attestation.json (Код C-06, задача 53.1).

Все проверки выполняются над копиями во временной директории: рабочие файлы
build_attestation.json и config/agent_keys.json не изменяются.

Позитивный кейс:    verify -> exit 0.
Негативные кейсы:   1) подмена 1 байта signature_b64;
                    2) подмена tree_sha256 после подписи;
                    3) revoked signer_id в копии registry;
                    4) несовпадение --expected-parent-sha256.
Каждый негативный кейс обязан завершиться exit != 0.
"""
from __future__ import annotations

import base64
import copy
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VERIFIER = ROOT / "scripts" / "verify_attestation.py"
sys.path.insert(0, str(ROOT / "scripts"))
from verify_attestation import DEFAULT_ATTESTATION, DEFAULT_KEYS  # noqa: E402


def run_verifier(
    attestation: Path, keys: Path, expected_parent: str | None = None
) -> tuple[int, str]:
    command = [
        sys.executable, str(VERIFIER),
        "--file", str(attestation),
        "--keys", str(keys),
    ]
    if expected_parent is not None:
        command += ["--expected-parent-sha256", expected_parent]
    result = subprocess.run(command, capture_output=True, text=True, cwd=ROOT, timeout=180)
    return result.returncode, (result.stdout + result.stderr).strip().replace("\n", " | ")


def write_json(path: Path, payload: object) -> None:
    path.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main() -> int:
    attestation = json.loads(DEFAULT_ATTESTATION.read_text(encoding="utf-8"))
    registry = json.loads(DEFAULT_KEYS.read_text(encoding="utf-8"))
    parent = attestation["parent_artifact_sha256"]

    with tempfile.TemporaryDirectory(prefix="frontierdoc-attestation-") as temp:
        folder = Path(temp)
        good_att = folder / "build_attestation.good.json"
        good_keys = folder / "agent_keys.good.json"
        write_json(good_att, attestation)
        write_json(good_keys, registry)

        results: list[tuple[str, bool, str]] = []
        code, message = run_verifier(good_att, good_keys, parent)
        results.append(("positive: валидная подпись", code == 0, message))

        bad_signature = copy.deepcopy(attestation)
        raw_signature = bytearray(base64.b64decode(bad_signature["signature_b64"], validate=True))
        raw_signature[0] ^= 0x01  # ровно один байт подписи
        bad_signature["signature_b64"] = base64.b64encode(bytes(raw_signature)).decode("ascii")
        sig_att = folder / "tampered_signature.json"
        write_json(sig_att, bad_signature)
        code, message = run_verifier(sig_att, good_keys, parent)
        results.append(("negative 1: подмена 1 байта signature_b64", code != 0, message))

        bad_tree = copy.deepcopy(attestation)
        head = "1" if bad_tree["tree_sha256"][0] != "1" else "0"
        bad_tree["tree_sha256"] = head + bad_tree["tree_sha256"][1:]
        tree_att = folder / "tampered_tree_sha256.json"
        write_json(tree_att, bad_tree)
        code, message = run_verifier(tree_att, good_keys, parent)
        results.append(("negative 2: подмена tree_sha256", code != 0, message))

        revoked_registry = copy.deepcopy(registry)
        entries = revoked_registry["agents"] if isinstance(revoked_registry, dict) else revoked_registry
        for entry in entries:
            if entry.get("agent_id") == attestation["signer_id"]:
                entry["status"] = "revoked"
        revoked_keys = folder / "agent_keys.revoked.json"
        write_json(revoked_keys, revoked_registry)
        code, message = run_verifier(good_att, revoked_keys, parent)
        results.append(("negative 3: revoked signer_id в registry", code != 0, message))

        wrong_parent = "0" * 64 if parent != "0" * 64 else "1" * 64
        code, message = run_verifier(good_att, good_keys, wrong_parent)
        results.append(("negative 4: несовпадение --expected-parent-sha256", code != 0, message))

    failed = False
    for name, ok, message in results:
        print(f"{'PASS' if ok else 'FAIL'}: {name}")
        print(f"      verifier: {message}")
        failed |= not ok
    if failed:
        print("ATTESTATION_NEGATIVE_TESTS_FAIL", file=sys.stderr)
        return 1
    print("ATTESTATION_NEGATIVE_TESTS_OK: 1 positive + 4 negative cases")
    return 0


if __name__ == "__main__":
    sys.exit(main())
