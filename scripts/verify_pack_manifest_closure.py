#!/usr/bin/env python3
"""Проактивный гейт замкнутости состава ZIP-пакета и manifest.json.

Найденная дыра: scripts/dry_run_merge.py копирует из архива ВСЕ файлы, кроме
самого manifest.json, а scripts/verify_package_lean_compiles.py компилирует
незадекларированные formal/*.lean. Сверка SHA-256 объявленных файлов при этом
зелёная, поэтому пакет молча приносит скрытый код (lakefile.lean, mix.exs,
scripts/*.py, config/*), которого нет в манифесте.

Гейт сравнивает множества имён файлов внутри ZIP (кроме manifest.json) и
путей из files[] манифеста. Fail-closed коды:

  MANIFEST_BAD_SCHEMA  — нет/битый manifest.json, не та схема, плохие записи files;
  MANIFEST_UNLISTED    — файл есть в ZIP, но не объявлен в манифесте;
  MANIFEST_MISSING     — файл объявлен, но в ZIP отсутствует;
  MANIFEST_DUP_PATH    — один и тот же path повторяется в files[];
  MANIFEST_SRC_PATH    — в пакете встречается путь src/ (ADR-001, Слой I заморожен).

SHA-256 здесь НЕ проверяется: это задача смежных гейтов. Назначение этого
гейта — замкнуть множество файлов, чтобы необъявленный байт вообще не попал
в контур приёмки. Пустой/незаданный каталог пакетов даёт явный SKIP (rc=0),
чтобы гейт можно было подключить в конвейер до появления самих пакетов.

Запуск:
    python3 scripts/verify_pack_manifest_closure.py --self-test
    python3 scripts/verify_pack_manifest_closure.py --packs-dir "$V66_PACKS_DIR"
"""
from __future__ import annotations

import argparse
import hashlib
import io
import json
import os
import sys
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

SCHEMA = "frontierdoc_pkg_manifest_v1"
MANIFEST_NAME = "manifest.json"
MUTATIONS = 4


def _is_safe_rel(rel: str) -> bool:
    """Относительный POSIX-путь без выхода из каталога распаковки."""
    if not rel or rel.endswith("/") or "\\" in rel:
        return False
    pure = PurePosixPath(rel)
    return not pure.is_absolute() and ".." not in pure.parts


def _is_src_path(rel: str) -> bool:
    """ADR-001: пакет Слоя II не имеет права нести пути src/."""
    return rel.replace("\\", "/").split("/", 1)[0] == "src"


def _read_manifest(raw: bytes) -> tuple[list[str], list[str]]:
    """Прочитать манифест из ZIP: вернуть объявленные пути и нарушения схемы."""
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError):
        return [], [f"MANIFEST_BAD_SCHEMA:{MANIFEST_NAME}:invalid_json"]

    # Схема v1: словарь с schema_version и непустым списком files[].path.
    if not isinstance(data, dict) or data.get("schema_version") != SCHEMA:
        return [], ["MANIFEST_BAD_SCHEMA:schema_version"]
    files = data.get("files")
    if not isinstance(files, list) or not files:
        return [], ["MANIFEST_BAD_SCHEMA:files"]

    declared: list[str] = []
    for index, item in enumerate(files):
        if not isinstance(item, dict) or not isinstance(item.get("path"), str):
            return [], [f"MANIFEST_BAD_SCHEMA:files[{index}]"]
        rel = item["path"]
        if not _is_safe_rel(rel):
            return [], [f"MANIFEST_BAD_SCHEMA:files[{index}].path"]
        declared.append(rel)
    return declared, []


def verify_zip(archive: Path) -> list[str]:
    """Проверить один ZIP, вернуть список нарушений (пусто = зелёный)."""
    try:
        with zipfile.ZipFile(archive) as zf:
            # Каталоги в ZIP — не файлы, в множество сравнения не входят.
            names = [info.filename for info in zf.infolist() if not info.is_dir()]
            try:
                raw_manifest = zf.read(MANIFEST_NAME)
            except KeyError:
                return [f"MANIFEST_BAD_SCHEMA:{MANIFEST_NAME}:absent"]
    except (zipfile.BadZipFile, OSError) as exc:
        return [f"ZIP_READ_FAIL:{exc}"]

    declared, problems = _read_manifest(raw_manifest)

    # src/ запрещён и в архиве, и в объявлениях: иначе гейт можно обойти,
    # задекларировав исходник, который смежные гейты уже пропускают по хешу.
    src_paths = sorted({rel for rel in names + declared if _is_src_path(rel)})
    problems.extend(f"MANIFEST_SRC_PATH:{rel}" for rel in src_paths)

    if not problems:
        # Сравнение именно множеств: порядок записей в ZIP/манифесте не важен.
        in_zip = set(names) - {MANIFEST_NAME}
        in_manifest = set(declared)
        for rel in sorted(in_zip - in_manifest):
            problems.append(f"MANIFEST_UNLISTED:{rel}")
        for rel in sorted(in_manifest - in_zip):
            problems.append(f"MANIFEST_MISSING:{rel}")
        # Дубль в files[] не видно через set(), поэтому считаем отдельно.
        for rel in sorted({path for path in declared if declared.count(path) > 1}):
            problems.append(f"MANIFEST_DUP_PATH:{rel}")

    return list(dict.fromkeys(problems))


def _write_zip(path: Path, payload: dict[str, bytes], declared: list[str]) -> None:
    """Собрать настоящий ZIP с манифестом v1 во временном каталоге самотеста."""
    manifest = {
        "schema_version": SCHEMA,
        "package_id": "pack-manifest-closure-self-test",
        "files": [
            {"path": rel, "sha256": hashlib.sha256(payload.get(rel, b"")).hexdigest()}
            for rel in declared
        ],
    }
    files = dict(payload)
    files[MANIFEST_NAME] = json.dumps(manifest, ensure_ascii=False, indent=2).encode("utf-8")
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        for rel in sorted(files):
            zf.writestr(rel, files[rel])


def self_test() -> int:
    """Позитивный контроль + 4 изолированные мутации RED→GREEN."""
    cases: list[tuple[str, bool, str]] = []
    with tempfile.TemporaryDirectory(prefix="packmanifest_selftest_") as tmp:
        packs = Path(tmp) / "packs"
        packs.mkdir()
        good = {"docs/note.md": b"note\n"}
        declared = ["docs/note.md"]

        # P0: эталонный пакет — замкнутое множество, зелёный результат.
        positive = packs / "positive.zip"
        _write_zip(positive, good, declared)
        cases.append(("P0 эталон -> GREEN", verify_zip(positive) == [], "GREEN"))

        # M1: в ZIP лишний файл, в манифесте его нет (скрытый lakefile.lean).
        m1 = packs / "m1_unlisted.zip"
        _write_zip(m1, {**good, "lakefile.lean": b"import Lake\n"}, declared)
        problems = verify_zip(m1)
        cases.append((
            "M1 необъявленный файл -> MANIFEST_UNLISTED",
            any(p.startswith("MANIFEST_UNLISTED") for p in problems),
            "MANIFEST_UNLISTED",
        ))

        # M2: файл объявлен, но из ZIP исчез.
        m2 = packs / "m2_missing.zip"
        _write_zip(m2, {}, declared)
        problems = verify_zip(m2)
        cases.append((
            "M2 объявленный файл отсутствует -> MANIFEST_MISSING",
            any(p.startswith("MANIFEST_MISSING") for p in problems),
            "MANIFEST_MISSING",
        ))

        # M3: один путь дважды в files[] — set() это не видит.
        m3 = packs / "m3_dup_path.zip"
        _write_zip(m3, good, declared + declared)
        problems = verify_zip(m3)
        cases.append((
            "M3 дубль path в манифесте -> MANIFEST_DUP_PATH",
            any(p.startswith("MANIFEST_DUP_PATH") for p in problems),
            "MANIFEST_DUP_PATH",
        ))

        # M4: src/ задекларирован и присутствует — множества замкнуты,
        # но ADR-001 нарушен; изолируем от M1, чтобы ловился именно src-код.
        m4 = packs / "m4_src_path.zip"
        _write_zip(m4, {**good, "src/leak.py": b"secret = 1\n"}, declared + ["src/leak.py"])
        problems = verify_zip(m4)
        cases.append((
            "M4 путь src/ -> MANIFEST_SRC_PATH",
            any(p.startswith("MANIFEST_SRC_PATH") for p in problems),
            "MANIFEST_SRC_PATH",
        ))

    positive_ok = cases[0][1]
    mutations = cases[1:]
    failed = [name for name, ok, _ in mutations if not ok]
    for name, ok, expected in cases:
        print(f"  {'OK  ' if ok else 'FAIL'} {name} [{expected}]")

    caught = len(mutations) - len(failed)
    if not positive_ok or failed:
        print(f"PACK_MANIFEST_CLOSURE_SELF_TEST_FAIL mutations_caught={caught}/{MUTATIONS}")
        if not positive_ok:
            print("  позитивный контроль не прошёл")
        for name in failed:
            print(f"  не поймано: {name}")
        return 1

    print(f"PACK_MANIFEST_CLOSURE_SELF_TEST_PASS mutations_caught={caught}/{MUTATIONS}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument(
        "--packs-dir",
        default=os.environ.get("V66_PACKS_DIR"),
        help="каталог ZIP-пакетов (по умолчанию V66_PACKS_DIR)",
    )
    ap.add_argument("--self-test", action="store_true", help="позитивный контроль + 4 мутации")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    # Нет каталога/пакетов — не ошибка: гейт подключается до появления артефактов.
    if not args.packs_dir:
        print("PACK_MANIFEST_CLOSURE_SKIP reason=NO_PACKS_DIR")
        return 0
    packs = Path(args.packs_dir)
    if not packs.is_dir():
        print(f"PACK_MANIFEST_CLOSURE_SKIP reason=PACKS_DIR_NOT_FOUND:{packs}")
        return 0
    archives = sorted(packs.glob("*.zip"))
    if not archives:
        print(f"PACK_MANIFEST_CLOSURE_SKIP reason=NO_PACKS_FOUND:{packs}")
        return 0

    failed: list[str] = []
    for archive in archives:
        problems = verify_zip(archive)
        if problems:
            failed.append(archive.name)
            print(f"FAIL {archive.name}")
            for problem in problems:
                print(f"  - {problem}")
        else:
            print(f"PASS {archive.name}")

    if failed:
        print(f"PACK_MANIFEST_CLOSURE_FAIL packages_failed={len(failed)}/{len(archives)}")
        return 1
    print(f"PACK_MANIFEST_CLOSURE_PASS packages={len(archives)}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
