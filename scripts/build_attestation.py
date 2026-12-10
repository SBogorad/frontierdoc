#!/usr/bin/env python3
"""Формирует build_attestation.json (Контур C, Том 44).

Вместо MD5 — артефактный SHA-256 и метаданные сборки: кто собрал, на чём,
сколько тестов и мутаций прошло. Файл кладётся в корень проекта и попадает
в релизный архив.

Запуск (в конце конвейера): python3 scripts/build_attestation.py [--parent <sha256>]
"""
from __future__ import annotations

import argparse
import base64
import os
import hashlib
import json
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "build_attestation.json"

# Общие функции подписи/канонизации живут в верификаторе (единственный источник истины).
sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_attestation import (  # noqa: E402
    SIGNATURE_ALG,
    SIGNER_ID,
    AttestationError,
    canonical_payload,
    ensure_registry_signer,
    ensure_signing_key,
    key_fingerprint,
    sign_message,
    verify_attestation as verify_attestation_file,
)
from source_tree_hash import source_tree_sha256  # noqa: E402


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def read_version() -> str:
    # Единственный источник версии — файл VERSION (он же читает router).
    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    if not version:
        raise SystemExit("VERSION пуст: укажите версию релиза")
    return version if version.startswith("v") else f"v{version}"


def tool_version(cmd: list[str]) -> str:
    try:
        out = subprocess.run(cmd, capture_output=True, text=True, timeout=30)
        text = (out.stdout or out.stderr).strip().splitlines()
        return text[0] if text else "unknown"
    except Exception:
        return "unknown"


def elixir_version() -> str:
    """`elixir --version` печатает две строки: Erlang и Elixir.
    Нужна именно вторая — раньше в поле попадала строка про Erlang/OTP."""
    try:
        out = subprocess.run(["elixir", "--version"], capture_output=True, text=True, timeout=60)
        for line in (out.stdout or "").splitlines():
            m = re.search(r"Elixir\s+([0-9][0-9.]*)", line)
            if m:
                return m.group(1)
        return "unknown"
    except Exception:
        return "unknown"


def run_elixir_tests() -> int:
    """Реально прогоняет mix test и берёт число пройденных тестов."""
    try:
        out = subprocess.run(
            ["mix", "test"], cwd=ROOT, capture_output=True, text=True, timeout=1200,
            env={**os.environ, "MIX_ENV": "test"},
        )
        m = re.search(r"(\d+)\s+tests?,\s*(\d+)\s+failures?", out.stdout)
        if m:
            passed, failed = int(m.group(1)), int(m.group(2))
            return passed - failed
        return 0
    except Exception:
        return 0


def count_gleam_tests() -> int:
    """Число unit-тестов Gleam — по фактическим `passed` в прогоне."""
    try:
        out = subprocess.run(
            ["gleam", "test"], cwd=ROOT, capture_output=True, text=True, timeout=600
        )
        m = re.search(r"(\d+)\s+passed", out.stdout + out.stderr)
        return int(m.group(1)) if m else 0
    except Exception:
        return 0


def count_mutations() -> int:
    """Всего мутаций в корпусе (знаменатель)."""
    try:
        src = (ROOT / "scripts" / "mutation_verify.py").read_text(encoding="utf-8")
        return len(re.findall(r"Мутация #\d+", src))
    except Exception:
        return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    # Родитель — фактический SHA-256 принятого HEAD v53.2.2 (карточка №85).
    ap.add_argument("--elixir-tests", type=int, default=None, help="Число Elixir-тестов (из конвейера)")
    ap.add_argument("--gleam-tests", type=int, default=None, help="Число Gleam-тестов (из конвейера)")
    ap.add_argument(
        "--mutation-killed",
        type=int,
        default=None,
        help="Сколько мутаций убито в реальном прогоне scripts/mutation_verify.py (Oma №539)",
    )
    ap.add_argument(
        "--mutation-total",
        type=int,
        default=None,
        help="Всего мутаций в корпусе (по умолчанию — из mutation_verify.py)",
    )
    ap.add_argument(
        "--parent",
        default=os.environ.get("FRONTIERDOC_PARENT_SHA256", ""),
        help="SHA-256 родительского архива (или переменная FRONTIERDOC_PARENT_SHA256)",
    )
    ap.add_argument(
        "--apk",
        default="deploy/mobile/android/app/build/outputs/apk/release/app-release.apk",
        help="Путь к подписанному APK (в аттестацию попадает только SHA-256, не сам файл)",
    )
    ap.add_argument(
        "--no-apk",
        action="store_true",
        help="BUILD_APK != 1: аттестация web-only, поля APK полностью отсутствуют",
    )
    args = ap.parse_args()

    if not args.parent:
        raise SystemExit(
            "не задан родительский артефакт: укажите --parent или FRONTIERDOC_PARENT_SHA256"
        )

    # ADR-011: canonical browser bundle is packages/ui_lustre/ -> priv/ui/lustre/
    bundle = ROOT / "priv" / "ui" / "lustre" / "frontierdoc_ui.js"
    apk = Path(args.apk).expanduser()
    if not apk.is_absolute():
        apk = ROOT / apk

    # Fail-Closed: без реального прогона мутаций поле не должно выглядеть зелёным.
    mutation_total = args.mutation_total if args.mutation_total is not None else count_mutations()
    mutation_killed = args.mutation_killed
    if mutation_killed is None:
        raise SystemExit(
            "MUTATION_GATE_FAILED: не передан --mutation-killed — запустите "
            "scripts/mutation_verify.py последовательно (не параллельно сборке) "
            "и передайте убитые/всего"
        )
    if mutation_total <= 0 or mutation_killed < 0:
        raise SystemExit(f"MUTATION_GATE_FAILED: некорректные счётчики {mutation_killed}/{mutation_total}")
    if mutation_killed < mutation_total:
        raise SystemExit(f"MUTATION_GATE_FAILED: убито {mutation_killed} из {mutation_total} мутаций")

    # APK обязателен: аттестация без хеша APK не описывает поставку, а пустое
    # поле проходило дальше и валило verify_attestation на другом шаге,
    # маскируя причину. На чистом worktree APK нет — отказываем здесь (Oma №595).
    if not args.no_apk and not apk.exists():
        raise SystemExit(
            f"APK_MISSING: нет {apk} — соберите APK (gradle assembleRelease) "
            f"или укажите путь через --apk. Аттестация без APK не описывает поставку."
        )
    apk_fields = {} if args.no_apk else {
        "apk_sha256": sha256_file(apk),
        "apk_bytes": apk.stat().st_size,
        "apk_name": apk.name,
    }

    tree_hash = source_tree_sha256(ROOT)

    # Регенерация аттестации внутри конвейера не должна «грязнить» дерево перед
    # CLEAN_WORKTREE_GUARD: если предыдущая подписанная аттестация уже описывает
    # ЭТО дерево, переиспользуем её метку времени (детерминированная сборка).
    # Любая подмена файла отбрасывается проверкой подписи и хеша дерева.
    built_at = os.environ.get("FRONTIERDOC_ATTESTATION_TIME", "").strip()
    if not built_at and OUT.is_file():
        try:
            verify_attestation_file(OUT, root=ROOT)
            prev = json.loads(OUT.read_text(encoding="utf-8"))
            if (
                prev.get("tree_sha256") == tree_hash
                and prev.get("version") == read_version()
                and prev.get("parent_artifact_sha256") == args.parent
            ):
                built_at = prev.get("built_at_utc", "")
        except Exception:
            built_at = ""
    if not built_at:
        built_at = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    attestation = {
        "version": read_version(),
        # tree_sha256 — хеш ВСЕГО исходного дерева (исходники, конфиги, docs).
        # build_attestation.json исключён намеренно: самоссылка ломает подпись.
        "tree_sha256": tree_hash,
        "artifact_sha256": sha256_file(bundle) if bundle.exists() else "",
        # APK из каталога сборки (исключён из tree_sha256 и ZIP) фиксируем хешем.
        # Отсутствие APK — явный отказ, а не пустое поле: пустой apk_sha256
        # проходил дальше, и verify_attestation падал уже на другом шаге,
        # маскируя причину. На чистом worktree APK нет (Oma №595).
        **apk_fields,
        "parent_artifact_sha256": args.parent,
        "builder_agent_id": "zed-deepseek-v4.1-flash@omarchy-linux",
        "gleam_version": tool_version(["gleam", "--version"]),
        "elixir_version": elixir_version(),
        "erlang_otp": tool_version(
            ["erl", "-noshell", "-eval", 'io:format("~s",[erlang:system_info(otp_release)]),halt().']
        ),
        "gleam_tests": args.gleam_tests if args.gleam_tests is not None else count_gleam_tests(),
        "elixir_tests": args.elixir_tests if args.elixir_tests is not None else run_elixir_tests(),
        # Oma №539: числитель и знаменатель раньше были ОДНИМ вызовом
        # (f"{count_mutations()}/{count_mutations()}"), поэтому поле физически
        # не могло показать провал. Теперь killed — только из реального прогона
        # mutation_verify.py (передаётся конвейером), и killed < total = отказ.
        "mutation_killed": mutation_killed,
        "mutation_total": mutation_total,
        "mutation_score": f"{mutation_killed}/{mutation_total}",
        "lustre_bundle_bytes": bundle.stat().st_size if bundle.exists() else 0,
        "built_at_utc": built_at,
        "hash_algorithm": "sha256",
        "signer_id": SIGNER_ID,
        "signature_alg": SIGNATURE_ALG,
        # Владелец продукта проставляет приёмку отдельным подписанным артефактом.
        "accepted_by_human_owner": None,
    }

    # Приватный ключ живёт вне репозитория; в archiv попадает только публичный.
    key_path, public_key, created = ensure_signing_key()
    ensure_registry_signer(public_key)

    # zip-поля больше не пишем: самоссылка делала подпись нестабильной.
    payload = canonical_payload(attestation)
    signature = sign_message(payload, key_path)
    attestation["signature_b64"] = base64.b64encode(signature).decode("ascii")

    OUT.write_text(json.dumps(attestation, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    apk_line = (
        f"apk_sha256={attestation['apk_sha256'][:16]}…, apk_bytes={attestation['apk_bytes']}"
        if not args.no_apk else "APK_SKIPPED"
    )
    print(f"✅ build_attestation.json: {attestation['version']}, "
          f"sha256={attestation['artifact_sha256'][:16]}…, "
          f"bundle={attestation['lustre_bundle_bytes']}б, {apk_line}")
    print(f"🔑 signer={SIGNER_ID} public_key_fp={key_fingerprint(public_key)} "
          f"key={key_path} {'generated' if created else 'existing'}")
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except AttestationError as exc:
        print(f"ATTESTATION_BUILD_FAIL: {exc}", file=sys.stderr)
        sys.exit(2)
