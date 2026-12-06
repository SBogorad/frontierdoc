#!/usr/bin/env python3
"""Единая безопасная распаковка недоверенных ZIP-пакетов (v66.4.1).

Метаданные архива проверяются `inspect_zip()` из verify_zip_intake_safety.py
ДО чтения содержимого; затем записи извлекаются вручную, без extractall:
каждый путь проверяется на выход за dest, симлинки и дубли запрещены.

    python3 scripts/zip_safe_extract.py --zip FILE --dest DIR
    python3 scripts/zip_safe_extract.py --self-test
"""
from __future__ import annotations

import argparse
import shutil
import sys
import tempfile
import warnings
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify_zip_intake_safety import (  # noqa: E402
    Limits,
    _write_zip,
    inspect_zip,
    is_symlink,
    unsafe_path_reason,
)


class SafeExtractError(RuntimeError):
    """Распаковка прервана до записи или при обнаружении небезопасной записи."""


def safe_extract(zip_path: str | Path, dest: str | Path) -> list[Path]:
    """Проверить архив и извлечь его в dest; вернуть список созданных файлов.

    Fail-Closed: любая проблема метаданных, symlink, дубль имени или путь,
    выходящий за dest, прерывает распаковку исключением SafeExtractError.
    """
    archive = Path(zip_path)
    target_root = Path(dest)
    problems = inspect_zip(archive, Limits())
    if problems:
        raise SafeExtractError("; ".join(problems))

    resolved_root = target_root.resolve()
    resolved_root.mkdir(parents=True, exist_ok=True)
    extracted: list[Path] = []
    with zipfile.ZipFile(archive) as zf:
        seen: set[str] = set()
        for info in zf.infolist():
            name = info.filename
            reason = unsafe_path_reason(name)
            if reason is not None:
                raise SafeExtractError(f"ZIP_UNSAFE_PATH: {name!r}: {reason}")
            if is_symlink(info):
                raise SafeExtractError(f"ZIP_SYMLINK: {name!r}: запись-симлинк")
            if name in seen:
                raise SafeExtractError(f"ZIP_DUP_ENTRY: {name!r}: дубль имени")
            seen.add(name)

            rel = name[:-1] if name.endswith("/") else name
            if not rel:
                continue
            parts = rel.split("/")
            if any(part in ("", ".", "..") for part in parts):
                raise SafeExtractError(f"ZIP_UNSAFE_PATH: {name!r}: не нормативный путь")
            candidate = target_root.joinpath(*parts).resolve()
            if candidate != resolved_root and resolved_root not in candidate.parents:
                raise SafeExtractError(f"ZIP_ESCAPE: {name!r}: путь вне каталога распаковки")

            if info.is_dir() or name.endswith("/"):
                candidate.mkdir(parents=True, exist_ok=True)
                continue
            if candidate.is_symlink():
                raise SafeExtractError(f"ZIP_SYMLINK: {name!r}: цель уже является симлинком")
            candidate.parent.mkdir(parents=True, exist_ok=True)
            with zf.open(info) as src, candidate.open("wb") as out:
                shutil.copyfileobj(src, out, length=1 << 16)
            extracted.append(candidate)
    return extracted


# ───────────────────────────── самотест ─────────────────────────────

def self_test() -> int:
    """Baseline GREEN и четыре RED-мутации: traversal, symlink, дубль, бомба."""
    cases = (
        ("M1 путь ../evil", [("../evil.txt", b"pwned", None)], "ZIP_UNSAFE_PATH"),
        ("M2 симлинк", [("link", b"../../etc/passwd", 0o120777)], "ZIP_SYMLINK"),
        ("M3 дубль имени", [("dup.txt", b"one", None), ("dup.txt", b"two", None)], "ZIP_DUP_ENTRY"),
        ("M4 ZIP-бомба ratio", [("bomb.txt", b"A" * 100000, None)], "ZIP_BOMB_RATIO"),
    )
    with tempfile.TemporaryDirectory(prefix="zip-safe-extract-selftest-") as td:
        root = Path(td)
        good = root / "good.zip"
        _write_zip(good, [("docs/readme.md", b"ok" * 64, None), ("manifest.json", b"{}", None)])
        baseline = root / "baseline"
        try:
            files = safe_extract(good, baseline)
        except SafeExtractError as exc:
            print(f"SELF_TEST_BASE_FAIL: корректный архив не распакован: {exc}")
            return 1
        if (len(files) != 2 or (baseline / "docs" / "readme.md").read_bytes() != b"ok" * 64
                or (baseline / "manifest.json").read_bytes() != b"{}"):
            print("SELF_TEST_BASE_FAIL: распакованные байты расходятся с архивом")
            return 1
        print("GREEN baseline: корректный архив распакован побайтово")

        caught = 0
        for number, (label, entries, expected) in enumerate(cases, start=1):
            pack = root / f"mutation_{number}.zip"
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", UserWarning)
                _write_zip(pack, entries)
            dest = root / f"dest_{number}"
            hit = False
            detail = ""
            try:
                safe_extract(pack, dest)
            except SafeExtractError as exc:
                detail = str(exc)
                hit = expected in detail
            else:
                detail = "исключение не выброшено"
            print(f"{'RED_OK' if hit else 'MISS'} {label}: ожидался {expected}; {detail}")
            if hit:
                caught += 1

    if caught != len(cases):
        print(f"ZIP_SAFE_EXTRACT_SELF_TEST_FAIL mutations_caught={caught}/{len(cases)}")
        return 1
    print(f"ZIP_SAFE_EXTRACT_SELF_TEST_PASS mutations_caught={caught}/{len(cases)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--zip", type=Path, default=None, help="архив для распаковки")
    ap.add_argument("--dest", type=Path, default=None, help="каталог распаковки")
    ap.add_argument("--self-test", action="store_true", help="RED→GREEN проверка хелпера")
    args = ap.parse_args()

    if args.self_test:
        return self_test()
    if args.zip is None or args.dest is None:
        print("ZIP_SAFE_EXTRACT_FAIL: нужны --zip и --dest (или --self-test)")
        return 1
    try:
        files = safe_extract(args.zip, args.dest)
    except (SafeExtractError, OSError, zipfile.BadZipFile) as exc:
        print(f"ZIP_SAFE_EXTRACT_FAIL: {exc}")
        return 1
    print(f"ZIP_SAFE_EXTRACT_PASS files={len(files)} dest={args.dest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
