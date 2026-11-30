#!/usr/bin/env python3
"""Deploy-манифест для Orca (Волна 1, сводное решение №450 п.1.5).

Генерируется автоматически из VERSION, git HEAD и фактических артефактов —
руками не правится. Публикуется РЯДОМ с релизным архивом: ZIP SHA-256 нельзя
положить внутрь самого ZIP (самоссылка ломает хеш архива).

Запуск (после сборки ZIP и APK):
    python3 scripts/build_deploy_manifest.py --zip <zip> --apk <apk>
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "deploy_manifest.json"
SCHEMA = "frontierdoc_deploy_manifest_v1"


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def git(*args: str) -> str:
    try:
        return subprocess.check_output(["git", "-C", str(ROOT), *args], text=True).strip()
    except Exception:
        return ""


def resolve(value: str) -> Path:
    path = Path(value).expanduser()
    return path if path.is_absolute() else ROOT / path


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--zip", default="")
    ap.add_argument("--apk", default="deploy/mobile/android/app/build/outputs/apk/release/app-release.apk")
    ap.add_argument("--out", default=str(OUT))
    args = ap.parse_args()

    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()

    attestation = {}
    att_path = ROOT / "build_attestation.json"
    if att_path.is_file():
        attestation = json.loads(att_path.read_text(encoding="utf-8"))

    zip_path = resolve(args.zip) if args.zip else None
    apk_path = resolve(args.apk)

    manifest = {
        "schema_version": SCHEMA,
        "version": version,
        "commit": git("rev-parse", "HEAD"),
        "commit_date": git("show", "-s", "--format=%cI", "HEAD"),
        "zip": {
            "name": zip_path.name if zip_path and zip_path.is_file() else None,
            "sha256": sha256_file(zip_path) if zip_path and zip_path.is_file() else None,
            "bytes": zip_path.stat().st_size if zip_path and zip_path.is_file() else 0,
        },
        "apk": {
            "name": apk_path.name if apk_path.is_file() else None,
            "sha256": sha256_file(apk_path) if apk_path.is_file() else None,
            "bytes": apk_path.stat().st_size if apk_path.is_file() else 0,
            "version_code": 65100 if version == "65.1.0" else (65200 if version == "65.2.0" else None),
        },
        "db_pool_size": int(os.environ.get("FRONTIER_DB_POOL_SIZE") or 20),
        "ports": {
            "http": int(os.environ.get("PORT") or 4000),
            "arm_client": 4001,
        },
        "parent_artifact_sha256": attestation.get("parent_artifact_sha256"),
        "tree_sha256": attestation.get("tree_sha256"),
        "generated_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "note": "Публикуется рядом с ZIP. ZIP SHA-256 внутри архива не дублируется (самоссылка); каноническая копия хеша — в <zip>.sha256.",
    }

    out = Path(args.out)
    out.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"DEPLOY_MANIFEST_OK {out} version={version} zip_sha256={(manifest['zip']['sha256'] or '')[:16]}…")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())