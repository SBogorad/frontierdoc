#!/usr/bin/env python3
"""Акт приёмки релиза: отдельный подписанный Ed25519 артефакт.

Зачем отдельный артефакт, а не поле в аттестации: `accepted_by_human_owner`
входит в EXCLUDED_FROM_PAYLOAD (см. scripts/verify_attestation.py), поэтому
приёмка, записанная туда, подписью не защищена — подмена текста не
обнаруживается проверкой. Здесь подписывается всё содержимое акта, включая
хеши артефактов и формулировку владельца.

Использование:
  scripts/acceptance_record.py create --version v54.1.0 \
      --zip <архив> --apk <apk> --attestation <build_attestation.json> \
      --owner-statement "…" --owner-statement-source "чат, 2026-11-24" \
      --check "…" --out acceptance/v54.1.0-acceptance.json
  scripts/acceptance_record.py verify --file acceptance/v54.1.0-acceptance.json
"""

from __future__ import annotations

import argparse
import base64
import importlib.util
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

_SPEC = importlib.util.spec_from_file_location(
    "verify_attestation", Path(__file__).with_name("verify_attestation.py")
)
att = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(att)

EXCLUDED_FROM_PAYLOAD = frozenset({"signature_b64"})
REGISTRY = ROOT / "acceptance" / "verifiers.json"
DEFAULT_VERIFIER_KEY = Path.home() / ".config" / "frontier_doc" / "droid_ed25519.key"


class AcceptanceError(Exception):
    """Ошибка акта приёмки (Fail-Closed)."""


def canonical_payload(record: dict) -> bytes:
    payload = {k: v for k, v in record.items() if k not in EXCLUDED_FROM_PAYLOAD}
    return json.dumps(
        payload, sort_keys=True, separators=(",", ":"), ensure_ascii=False
    ).encode("utf-8")


def registry_path(path: Path | None = None) -> Path:
    return Path(path or os.environ.get("FRONTIERDOC_ACCEPTANCE_REGISTRY") or REGISTRY)


def load_verifiers(path: Path | None = None) -> list[dict]:
    file = registry_path(path)
    if not file.exists():
        return []
    data = json.loads(file.read_text(encoding="utf-8"))
    entries = data.get("verifiers", []) if isinstance(data, dict) else data
    if not isinstance(entries, list):
        raise AcceptanceError(f"{file}: ожидается список проверяющих")
    return entries


def register_verifier(signer_id: str, public_key: bytes, path: Path | None = None) -> Path:
    file = registry_path(path)
    entries = load_verifiers(path)
    fingerprint = att.key_fingerprint(public_key)
    for entry in entries:
        if entry.get("signer_id") == signer_id:
            if entry.get("public_key_fp") != fingerprint:
                raise AcceptanceError(
                    f"{signer_id}: ключ не совпадает с записью в реестре "
                    f"({entry.get('public_key_fp')} != {fingerprint})"
                )
            return file
    entries.append(
        {
            "signer_id": signer_id,
            "public_key_fp": fingerprint,
            "public_key_b64": base64.b64encode(public_key).decode("ascii"),
            "role": "acceptance-verifier",
        }
    )
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(
        json.dumps({"verifiers": entries}, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    return file


def create(args: argparse.Namespace) -> int:
    zip_path = Path(args.zip).expanduser()
    apk_path = Path(args.apk).expanduser()
    attestation_path = Path(args.attestation).expanduser()
    for path in (zip_path, apk_path, attestation_path):
        if not path.exists():
            raise AcceptanceError(f"нет файла: {path}")

    statement = args.owner_statement.strip()
    if not statement:
        raise AcceptanceError(
            "не передана формулировка владельца (--owner-statement); "
            "выдумывать приёмку нельзя"
        )

    attestation = json.loads(attestation_path.read_text(encoding="utf-8"))
    record = {
        "version": args.version or attestation.get("version", ""),
        "zip_name": zip_path.name,
        "zip_bytes": zip_path.stat().st_size,
        "zip_sha256": att.sha256_file(zip_path),
        "apk_name": apk_path.name,
        "apk_bytes": apk_path.stat().st_size,
        "apk_sha256": att.sha256_file(apk_path),
        "attestation_tree_sha256": attestation.get("tree_sha256", ""),
        "attestation_signer_id": attestation.get("signer_id", ""),
        "attestation_parent_sha256": attestation.get("parent_artifact_sha256", ""),
        "verifier_agent_id": args.verifier,
        "verifier_checks": list(args.check or []),
        "owner_statement": statement,
        "owner_statement_source": args.owner_statement_source,
        "owner_signature_b64": None,
        "owner_signature_note": (
            "Собственная подпись владельца ещё не получена. Акт фиксирует "
            "проверенные хеши и дословную формулировку владельца."
        ),
        "created_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "hash_algorithm": "sha256",
        "record_signer_id": args.signer_id,
        "signature_alg": att.SIGNATURE_ALG,
    }

    key_path = Path(args.key).expanduser()
    key_path, public_key, created = att.ensure_signing_key(key_path)
    if created:
        print(f"🔑 создан новый ключ проверяющего: {key_path}")
    register_verifier(args.signer_id, public_key)
    record["record_signer_public_key_fp"] = att.key_fingerprint(public_key)
    record["signature_b64"] = base64.b64encode(
        att.sign_message(canonical_payload(record), key_path)
    ).decode("ascii")

    out = Path(args.out).expanduser()
    if not out.is_absolute():
        out = ROOT / out
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(record, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        f"✅ {out.relative_to(ROOT)}: {record['version']} zip={record['zip_sha256'][:16]}… "
        f"apk={record['apk_sha256'][:16]}… signer={args.signer_id}"
    )
    return 0


def verify(args: argparse.Namespace) -> int:
    file = Path(args.file).expanduser()
    record = json.loads(file.read_text(encoding="utf-8"))
    signature = record.get("signature_b64")
    if not signature:
        raise AcceptanceError("в акте нет signature_b64")

    signer_id = record.get("record_signer_id", "")
    entries = load_verifiers(args.registry)
    entry = next((e for e in entries if e.get("signer_id") == signer_id), None)
    if entry is None:
        raise AcceptanceError(f"проверяющий {signer_id} не найден в реестре актов")
    public_key = base64.b64decode(entry["public_key_b64"], validate=True)
    if entry.get("public_key_fp") != att.key_fingerprint(public_key):
        raise AcceptanceError("запись реестра повреждена: отпечаток не совпадает с ключом")

    # Полезная нагрузка — всё содержимое акта, кроме самой подписи, включая
    # отпечаток ключа проверяющего: подмена ключа или текста ломает подпись.
    if not att.verify_signature(
        public_key, canonical_payload(record), base64.b64decode(signature)
    ):
        raise AcceptanceError("подпись акта не сходится: содержимое изменено")
    if record.get("record_signer_public_key_fp") != att.key_fingerprint(public_key):
        raise AcceptanceError("отпечаток ключа в акте не совпадает с реестром")

    if args.zip:
        zip_path = Path(args.zip).expanduser()
        actual = att.sha256_file(zip_path)
        if actual != record.get("zip_sha256"):
            raise AcceptanceError(f"{zip_path.name}: хеш не совпадает с актом")
    if args.apk:
        apk_path = Path(args.apk).expanduser()
        actual = att.sha256_file(apk_path)
        if actual != record.get("apk_sha256"):
            raise AcceptanceError(f"{apk_path.name}: хеш не совпадает с актом")

    print(
        f"ACCEPTANCE_OK version={record.get('version')} signer={signer_id} "
        f"zip={record.get('zip_sha256', '')[:16]}… apk={record.get('apk_sha256', '')[:16]}…"
    )
    print(
        "⚠️ owner_signature_b64=null: собственной подписи владельца в акте нет, "
        "зафиксирована только его формулировка и источник."
        if not record.get("owner_signature_b64")
        else "владелец подписал акт своей подписью"
    )
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Акт приёмки релиза (Ed25519)")
    sub = parser.add_subparsers(dest="command", required=True)

    create_parser = sub.add_parser("create", help="создать и подписать акт")
    create_parser.add_argument("--version", default="")
    create_parser.add_argument("--zip", required=True)
    create_parser.add_argument("--apk", required=True)
    create_parser.add_argument("--attestation", required=True)
    create_parser.add_argument("--owner-statement", default="")
    create_parser.add_argument("--owner-statement-source", default="")
    create_parser.add_argument("--verifier", default="droid@omarchy-linux")
    create_parser.add_argument("--check", action="append", default=[])
    create_parser.add_argument("--signer-id", default="droid")
    create_parser.add_argument(
        "--key", default=os.environ.get("FRONTIERDOC_ACCEPTANCE_KEY") or str(DEFAULT_VERIFIER_KEY)
    )
    create_parser.add_argument("--out", required=True)

    verify_parser = sub.add_parser("verify", help="проверить подпись и хеши акта")
    verify_parser.add_argument("--file", required=True)
    verify_parser.add_argument("--registry", default=None)
    verify_parser.add_argument("--zip", default=None)
    verify_parser.add_argument("--apk", default=None)

    args = parser.parse_args(argv)
    try:
        if args.command == "create":
            return create(args)
        return verify(args)
    except AcceptanceError as exc:
        print(f"ACCEPTANCE_FAIL: {exc}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
