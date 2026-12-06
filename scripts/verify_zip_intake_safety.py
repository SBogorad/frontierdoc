#!/usr/bin/env python3
"""Проактивный гейт безопасной распаковки недоверенных ZIP-пакетов.

Проблема (найдена при ревизии v66.4.0): пять скриптов распаковывают чужие
архивы голым `extractall` — dry_run_merge.py, verify_package_lean_compiles.py,
verify_v66_wave2.py, verify_attestation.py, verify_sidecars.py. CPython сам
отсекает `../` при извлечении, но на это нельзя опираться: симлинки и
ZIP-бомбы (/META-INF/… с коэффициентом сжатия в сотни раз) не ловились. Этот гейт проверяет МЕТАДАННЫЕ архива ДО любой распаковки.

Запуск по каталогу пакетов (иначе путь из окружения V66_PACKS_DIR):

    python3 scripts/verify_zip_intake_safety.py --packs-dir /tmp/v6640_packs
    python3 scripts/verify_zip_intake_safety.py            # V66_PACKS_DIR или SKIP
    python3 scripts/verify_zip_intake_safety.py --self-test

Fail-Closed: подозрительная запись, дубль имени, симлинк или превышение
лимита блокируют прогон ненулевым кодом. Пустой/незаданный каталог — явный
SKIP с кодом 0, чтобы не ломать сборки без пакетов (конвейер вызывает гейт
всегда, а self-test доказывает, что он не декорация).
"""
from __future__ import annotations

import argparse
import os
import stat
import sys
import tempfile
import zipfile
from dataclasses import dataclass
from pathlib import Path

MIB = 1024 * 1024


@dataclass(frozen=True)
class Limits:
    """Пределы Fail-Closed; все три проверяются до чтения содержимого."""

    max_files: int = 20000
    max_bytes: int = 256 * MIB
    max_ratio: float = 200.0


def unsafe_path_reason(name: str) -> str | None:
    """Вернуть причину небезопасного имени или None для нормативного пути."""
    if not name:
        return "пустое имя"
    # Абсолютные пути: POSIX и Windows (включая UNC и диск C:).
    if name.startswith(("/", "\\")):
        return "абсолютный путь"
    if len(name) >= 2 and name[0].isalpha() and name[1] == ":":
        return "абсолютный путь с указанием диска"
    # Обратный слеш не является разделителем в ZIP: разные распаковщики
    # трактуют его по-разному, поэтому запрещаем его в любом положении.
    if "\\" in name:
        return "обратный слеш"
    parts = name.split("/")
    # Завершающий слеш у каталога — норма; убираем только его, чтобы не
    # превратить обычную запись каталога в «пустой сегмент».
    if parts and parts[-1] == "":
        parts = parts[:-1]
    if any(part == "" for part in parts):
        return "пустой сегмент"
    if any(part == ".." for part in parts):
        return "сегмент .."
    # '.' не меняет путь, но позволяет сделать два разных имени для одного
    # файла и обойти проверку дублей.
    if any(part == "." for part in parts):
        return "сегмент ."
    return None


def is_symlink(info: zipfile.ZipInfo) -> bool:
    """Симлинк в ZIP кодируется в старших 16 битах external_attr (Unix mode)."""
    mode = (info.external_attr >> 16) & 0xFFFF
    return stat.S_IFMT(mode) == stat.S_IFLNK


def inspect_zip(path: Path, limits: Limits) -> list[str]:
    """Проверить один архив по его индексу, НЕ распаковывая. Возвращает коды."""
    try:
        with zipfile.ZipFile(path) as zf:
            infos = zf.infolist()
    except (OSError, zipfile.BadZipFile, EOFError) as exc:
        return [f"ZIP_UNREADABLE: {path.name}: индекс не читается: {exc}"]

    problems: list[str] = []
    exact: dict[str, str] = {}
    folded: dict[str, str] = {}

    for info in infos:
        name = info.filename
        reason = unsafe_path_reason(name)
        if reason:
            problems.append(f"ZIP_UNSAFE_PATH: {path.name}!{name!r}: {reason}")
        if is_symlink(info):
            problems.append(f"ZIP_SYMLINK: {path.name}!{name!r}: запись-симлинк")
        if name in exact:
            problems.append(f"ZIP_DUP_ENTRY: {path.name}!{name!r}: точный дубль имени")
        else:
            exact[name] = name
        key = name.casefold()
        if key in folded and folded[key] != name:
            problems.append(
                f"ZIP_DUP_ENTRY: {path.name}!{name!r}: коллизия с {folded[key]!r} без учёта регистра"
            )
        else:
            folded[key] = name

        # file_size/compress_size: у stored-записей равно 1; нулевой
        # compress_size при непустом file_size считаем бомбой (Fail-Closed).
        if info.file_size > 0:
            if info.compress_size > 0:
                ratio = info.file_size / info.compress_size
            else:
                ratio = float("inf")
            if ratio > limits.max_ratio:
                problems.append(
                    f"ZIP_BOMB_RATIO: {path.name}!{name!r}: "
                    f"{ratio:.1f} > {limits.max_ratio:g} "
                    f"({info.file_size}/{info.compress_size} Б)"
                )

    if len(infos) > limits.max_files:
        problems.append(
            f"ZIP_TOO_MANY_FILES: {path.name}: {len(infos)} > {limits.max_files}"
        )
    total = sum(info.file_size for info in infos)
    if total > limits.max_bytes:
        problems.append(
            f"ZIP_TOO_LARGE: {path.name}: {total} > {limits.max_bytes} Б до сжатия"
        )
    return problems


def check_packs(packs_dir: Path, limits: Limits) -> list[str]:
    """Проверить все *.zip в каталоге, не извлекая ни одного."""
    problems: list[str] = []
    for pack in sorted(packs_dir.glob("*.zip")):
        problems.extend(inspect_zip(pack, limits))
    return problems


# ───────────────────────────── самотест ─────────────────────────────

def _write_zip(path: Path, entries: list[tuple[str, bytes, int | None]]) -> None:
    """Собрать настоящий zip с сырыми именами и внешними атрибутами."""
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as zf:
        for name, data, unix_mode in entries:
            info = zipfile.ZipInfo(name, date_time=(2026, 12, 6, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            if unix_mode is not None:
                info.external_attr = unix_mode << 16
            zf.writestr(info, data)


def self_test() -> int:
    """Четыре мутации RED→GREEN плюс позитивный контроль на корректном архиве."""
    default = Limits()
    cases = (
        ("M1 путь ../evil", [("../evil", b"pwned", None)], "ZIP_UNSAFE_PATH", default),
        ("M2 абсолютный путь", [("/etc/evil", b"pwned", None)], "ZIP_UNSAFE_PATH", default),
        ("M3 симлинк", [("link", b"../../etc/passwd", 0o120777)], "ZIP_SYMLINK", default),
        (
            "M4 превышение лимита файлов",
            [(f"f{i}.txt", b"x", None) for i in range(4)],
            "ZIP_TOO_MANY_FILES",
            Limits(max_files=3),
        ),
    )
    caught = 0
    with tempfile.TemporaryDirectory(prefix="zip-intake-selftest-") as td:
        root = Path(td)
        good = root / "good.zip"
        _write_zip(good, [("docs/readme.md", b"ok" * 64, None), ("manifest.json", b"{}", None)])
        base = inspect_zip(good, default)
        if base:
            print(f"SELF_TEST_BASE_FAIL: корректный архив не проходит: {base}")
            return 1
        print("GREEN корректный архив: проверки индекса пройдены")

        for number, (label, entries, expected, limits) in enumerate(cases, start=1):
            pack = root / f"mutation_{number}.zip"
            _write_zip(pack, entries)
            # Защита от самообмана: если zipfile «починил» имя при записи,
            # мутация не достигла бы гейта, и self-test обязан упасть.
            with zipfile.ZipFile(pack) as zf:
                written = [info.filename for info in zf.infolist()]
            expected_names = [entry[0] for entry in entries]
            if written != expected_names:
                print(f"SELF_TEST_FIXTURE_FAIL: {label}: записано {written!r}")
                return 1
            found = inspect_zip(pack, limits)
            hit = any(problem.startswith(expected) for problem in found)
            print(f"{'RED_OK' if hit else 'MISS'} {label}: ожидался {expected}; {found}")
            if hit:
                caught += 1

    if caught != len(cases):
        print(f"ZIP_INTAKE_SELF_TEST_FAIL mutations_caught={caught}/{len(cases)}")
        return 1
    print(f"ZIP_INTAKE_SELF_TEST_PASS mutations_caught={caught}/{len(cases)}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--packs-dir", type=Path, default=None, help="каталог с недоверенными *.zip")
    ap.add_argument("--max-files", type=int, default=Limits.max_files, help="лимит записей")
    ap.add_argument("--max-bytes", type=int, default=Limits.max_bytes, help="лимит суммы file_size")
    ap.add_argument("--max-ratio", type=float, default=Limits.max_ratio, help="лимит сжатия на запись")
    ap.add_argument("--self-test", action="store_true", help="проверить гейт на живых ZIP-фикстурах")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    if args.max_files <= 0 or args.max_bytes <= 0 or args.max_ratio <= 0:
        print("ZIP_INTAKE_SAFETY_FAIL: лимиты должны быть положительными")
        return 1
    limits = Limits(max_files=args.max_files, max_bytes=args.max_bytes, max_ratio=args.max_ratio)

    packs_dir = args.packs_dir
    if packs_dir is None:
        env_dir = os.environ.get("V66_PACKS_DIR", "").strip()
        packs_dir = Path(env_dir) if env_dir else None
    if packs_dir is None:
        print("ZIP_INTAKE_SAFETY_SKIP reason=каталог не задан (--packs-dir или V66_PACKS_DIR)")
        return 0
    if not packs_dir.is_dir():
        print(f"ZIP_INTAKE_SAFETY_SKIP reason=каталог {packs_dir} отсутствует")
        return 0
    packs = sorted(packs_dir.glob("*.zip"))
    if not packs:
        print(f"ZIP_INTAKE_SAFETY_SKIP reason=в каталоге {packs_dir} нет *.zip")
        return 0

    problems = check_packs(packs_dir, limits)
    if problems:
        print(f"ZIP_INTAKE_SAFETY_FAIL packages={len(packs)} problems={len(problems)}")
        for problem in problems:
            print("  -", problem)
        return 1
    print(f"ZIP_INTAKE_SAFETY_PASS packages={len(packs)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
