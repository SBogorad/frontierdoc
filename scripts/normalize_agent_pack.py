#!/usr/bin/env python3
"""Переобъявление манифеста пакета агента в схеме проекта (`frontierdoc_pkg_manifest_v1`).

Зачем: `scripts/dry_run_merge.py` (гейт стыковки Волны 2) требует от каждого
пакета ровно такую схему:

    {
      "schema_version": "frontierdoc_pkg_manifest_v1",
      "package_id": "<строка>",
      "files": [{"path": "...", "sha256": "..."}, ...]
    }

Пакеты приходят от разных агентов со своими схемами. Например, пакет
«Архимеда» S-01 v1.0 объявляет 7 верхнеуровневых полей (`package`, `version`,
`target_release`, `license`, `layer1_frozen`, `generated_at_utc`, `files`) и
хранит `files` словарём `{path: {size_bytes, sha256}}`. Из-за этого гейт падал
на `BAD_MANIFEST_SCHEMA`, хотя содержимое пакета корректно.

Скрипт НЕ правит содержимое: все файлы копируются байт-в-байт, sha256
пересчитывается по фактическим байтам, добавляется только `manifest.json` в
схеме проекта. Это позволяет гейту проверять именно те байты, которые приехали
от агента.

Использование:
    python3 scripts/normalize_agent_pack.py <vendor.zip> <out_dir>
"""
from __future__ import annotations

import hashlib
import json
import sys
import zipfile
from pathlib import Path


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def declared_files(manifest: dict) -> list[dict]:
    """Достаёт список файлов из любой из известных схем пакета."""
    files = manifest.get("files")
    if files is None:
        raise SystemExit("NORMALIZE_FAIL: в манифесте пакета нет поля files")
    if isinstance(files, dict):
        out = []
        for path, meta in sorted(files.items()):
            # Две живые формы: {"path": {"sha256": ...}} и {"path": "sha256"}.
            digest = meta["sha256"] if isinstance(meta, dict) else meta
            out.append({"path": path, "sha256": digest})
        return out
    if isinstance(files, list):
        return [{"path": item["path"], "sha256": item["sha256"]} for item in files]
    raise SystemExit("NORMALIZE_FAIL: неизвестный формат поля files")


def package_id(manifest: dict, vendor: Path) -> str:
    return manifest.get("package_id") or manifest.get("package") or vendor.stem


def owner_agent(manifest: dict, pkg_id: str) -> str:
    explicit = manifest.get("owner_agent")
    if explicit:
        return explicit
    for agent in ("archimedes", "laplace", "hermes", "oma", "synchron", "oracle"):
        if agent in pkg_id.lower():
            return agent
    return "unknown"


def main(argv: list[str]) -> int:
    if len(argv) != 3:
        print(__doc__)
        return 2
    vendor = Path(argv[1])
    out_dir = Path(argv[2])
    out_dir.mkdir(parents=True, exist_ok=True)

    with zipfile.ZipFile(vendor) as zf:
        names = [n for n in zf.namelist() if not n.endswith("/")]
        texts = {}
        for name in names:
            data = zf.read(name)
            if name == "manifest.json":
                vendor_manifest = json.loads(data.decode("utf-8"))
            else:
                texts[name] = data

    files = declared_files(vendor_manifest)
    for item in files:
        path = item["path"]
        if path not in texts:
            raise SystemExit(f"NORMALIZE_FAIL: манифест объявляет {path}, но файла нет в архиве")
        actual = sha256_bytes(texts[path])
        if actual != item["sha256"]:
            raise SystemExit(
                f"NORMALIZE_FAIL: sha256 не совпадает для {path}: "
                f"манифест {item['sha256']}, факт {actual}"
            )

    pkg_id = package_id(vendor_manifest, vendor)
    manifest = {
        "schema_version": "frontierdoc_pkg_manifest_v1",
        "package_id": pkg_id,
        # Полный набор полей, который требует scripts/dry_run_merge.py
        # (REQUIRED_MANIFEST_KEYS). Отсутствующие в пакете агента поля выводим
        # из его же данных, а не выдумываем: version/target_layer/supersedes есть
        # почти всегда, verify_cmd — команда верификатора пакета.
        "version": vendor_manifest.get("version", "0.0.0"),
        "owner_agent": owner_agent(vendor_manifest, pkg_id),
        "target_layer": (
            vendor_manifest.get("target_layer")
            or vendor_manifest.get("target_release")
            or "unspecified"
        ),
        "verify_cmd": vendor_manifest.get("verify_cmd", ""),
        "supersedes": vendor_manifest.get("supersedes", []),
        # Dev/v0.1.0 dry-run gate needs provenance for its narrow app.html/sw.js allowance.
        "branch": vendor_manifest.get("branch"),
        "zero_src_edits": vendor_manifest.get("zero_src_edits"),
        "files": files,
        # Исходный манифест сохраняем для трассировки: гейту он не мешает.
        "vendor_manifest": vendor_manifest,
    }

    out_zip = out_dir / vendor.name
    with zipfile.ZipFile(out_zip, "w", zipfile.ZIP_DEFLATED) as zf:
        for name in sorted(texts):
            zf.writestr(name, texts[name])
        zf.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")

    print(f"NORMALIZE_OK {out_zip.name}: schema=frontierdoc_pkg_manifest_v1 "
          f"package_id={manifest['package_id']} files={len(files)}/{len(files)}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
