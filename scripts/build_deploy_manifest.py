#!/usr/bin/env python3
"""Deploy-манифест для Orca (Волна 1, сводное решение №450 п.1.5; правки аудита №466–№469).

Генерируется автоматически из VERSION, git HEAD, build.gradle и фактических
артефактов — руками не правится. Публикуется РЯДОМ с релизным архивом: ZIP
SHA-256 нельзя положить внутрь самого ZIP (самоссылка ломает хеш архива).

Отличия от первой версии (по замечаниям аудита):
* `versionCode` берётся из `deploy/mobile/android/app/build.gradle`, а не из
  захардкоженной таблицы версий;
* нет `null`-значений: если артефакт не передан или отсутствует — Fail-Closed;
* один канонический файл `deploy_manifest_v<version>.json` (без дубля
  `deploy_manifest.json`).

Запуск (после сборки ZIP и APK):
    python3 scripts/build_deploy_manifest.py --zip <zip> --apk <apk>
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCHEMA = "frontierdoc_deploy_manifest_v1"
GRADLE = ROOT / "deploy" / "mobile" / "android" / "app" / "build.gradle"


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


def gradle_version_code() -> int:
    """versionCode из build.gradle — единственный источник для APK."""
    text = GRADLE.read_text(encoding="utf-8")
    match = re.search(r"versionCode\s+(\d+)", text)
    if not match:
        raise SystemExit(f"DEPLOY_MANIFEST_FAIL: не найден versionCode в {GRADLE}")
    return int(match.group(1))


def gradle_version_name() -> str:
    text = GRADLE.read_text(encoding="utf-8")
    match = re.search(r'versionName\s+"([^"]+)"', text)
    if not match:
        raise SystemExit(f"DEPLOY_MANIFEST_FAIL: не найден versionName в {GRADLE}")
    return match.group(1)


def require_file(value: str, flag: str) -> Path:
    path = Path(value).expanduser()
    if not path.is_absolute():
        path = ROOT / path
    if not path.is_file():
        raise SystemExit(f"DEPLOY_MANIFEST_FAIL: {flag} указывает на отсутствующий файл: {path}")
    return path


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--zip", required=True)
    ap.add_argument("--apk", required=True)
    ap.add_argument("--out", default="")
    args = ap.parse_args()

    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit(f"DEPLOY_MANIFEST_FAIL: VERSION={version!r} не X.Y.Z")

    zip_path = require_file(args.zip, "--zip")
    apk_path = require_file(args.apk, "--apk")

    version_code = gradle_version_code()
    version_name = gradle_version_name()
    if version_name != version:
        raise SystemExit(
            f"DEPLOY_MANIFEST_FAIL: versionName в build.gradle ({version_name}) != VERSION ({version})"
        )

    attestation = {}
    att_path = ROOT / "build_attestation.json"
    if att_path.is_file():
        attestation = json.loads(att_path.read_text(encoding="utf-8"))

    manifest = {
        "schema_version": SCHEMA,
        "version": version,
        "commit": git("rev-parse", "HEAD"),
        "commit_date": git("show", "-s", "--format=%cI", "HEAD"),
        "zip": {
            "name": zip_path.name,
            "sha256": sha256_file(zip_path),
            "bytes": zip_path.stat().st_size,
        },
        "apk": {
            "name": apk_path.name,
            "sha256": sha256_file(apk_path),
            "bytes": apk_path.stat().st_size,
            "version_code": version_code,
            "version_name": version_name,
        },
        "db_pool_size": int(os.environ.get("FRONTIER_DB_POOL_SIZE") or 20),
        "ports": {
            "http": int(os.environ.get("PORT") or 4000),
            "arm_client_note": "4001 — локальный АРМ-клиент (run_dual_apps_omarchy.sh), не порт контейнера",
        },
        "parent_artifact_sha256": attestation.get("parent_artifact_sha256") or git("rev-parse", "HEAD~1"),
        "tree_sha256": attestation.get("tree_sha256") or "",
        "generated_at_utc": datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "note": "Публикуется рядом с ZIP. ZIP SHA-256 внутри архива не дублируется (самоссылка); каноническая копия хеша — в <zip>.sha256.",
    }

    out = Path(args.out) if args.out else ROOT / f"deploy_manifest_v{version}.json"
    out.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(
        f"DEPLOY_MANIFEST_OK {out.name} version={version} versionCode={version_code} "
        f"zip_sha256={manifest['zip']['sha256'][:16]}…"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())