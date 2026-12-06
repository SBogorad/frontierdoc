#!/usr/bin/env python3
"""Гейт прав доступа к APK-keystore (Контур 3, v66.4.1).

Угроза из ``docs/SECURITY_THREAT_MODEL.md`` (п. 1.5): keystore
``frontierdoc-release.jks`` с режимом 0644. Гейт требует:

* файл существует и не лежит в git-дереве проекта;
* режим файла ровно 0600;
* родительский каталог ровно 0700;
* ``signing.properties`` рядом с ключом (если есть) тоже 0600.

Ни пароль, ни содержимое ключа никогда не печатаются и не читаются как текст.

    python3 scripts/verify_apk_keystore_permissions.py
    python3 scripts/verify_apk_keystore_permissions.py --keystore /path/to/release.jks
    python3 scripts/verify_apk_keystore_permissions.py --self-test
"""
from __future__ import annotations

import argparse
import os
import stat
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_KEYSTORE = (
    Path("~/.local/share/frontierdoc-apk/frontierdoc-release.jks")
    if os.name == "nt"
    else Path.home() / ".local" / "share" / "frontierdoc-apk" / "frontierdoc-release.jks"
)


def inside_git_tree(path: Path) -> bool:
    """True, если путь (или его цель) находится под корнем проекта."""
    for candidate in (path.expanduser().absolute(), path.expanduser().resolve()):
        try:
            candidate.relative_to(ROOT)
            return True
        except ValueError:
            continue
    return False


def check_keystore(keystore: Path) -> list[str]:
    path = keystore.expanduser()
    problems: list[str] = []
    if not path.exists() or not path.is_file():
        return [f"keystore не найден или не является файлом: {path}"]
    if inside_git_tree(path):
        problems.append(f"keystore находится внутри git-дерева проекта: {path}")

    resolved = path.resolve()
    mode = stat.S_IMODE(resolved.stat().st_mode)
    if mode != 0o600:
        problems.append(f"режим keystore {mode:04o} != 0600: {path}")

    parent = resolved.parent
    if parent.is_dir():
        parent_mode = stat.S_IMODE(parent.stat().st_mode)
        if parent_mode != 0o700:
            problems.append(f"режим каталога keystore {parent_mode:04o} != 0700: {parent}")
    else:
        problems.append(f"каталог keystore отсутствует: {parent}")

    props = parent / "signing.properties"
    if props.exists():
        if not props.is_file():
            problems.append(f"signing.properties не является файлом: {props}")
        else:
            props_mode = stat.S_IMODE(props.stat().st_mode)
            if props_mode != 0o600:
                problems.append(f"режим signing.properties {props_mode:04o} != 0600: {props}")
    return problems


def self_test() -> int:
    passed = 0
    total = 5
    with tempfile.TemporaryDirectory(prefix="apk-keystore-selftest-") as td:
        root = Path(td)
        parent = root / "frontierdoc-apk"
        parent.mkdir(mode=0o700)
        parent.chmod(0o700)

        good = parent / "frontierdoc-release.jks"
        good.write_bytes(b"self-test keystore stub")
        good.chmod(0o600)
        problems = check_keystore(good)
        ok = not problems
        print(f"{'GREEN_OK' if ok else 'GREEN_FAIL'} G1 режим 0600: {problems}")
        passed += int(ok)

        props = parent / "signing.properties"
        props.write_text("storePass=CHANGE_ME\n", encoding="utf-8")
        props.chmod(0o644)
        problems = check_keystore(good)
        hit = any("signing.properties" in item and "0600" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M1 signing.properties 0644: {problems}")
        passed += int(hit)
        props.chmod(0o600)
        problems = check_keystore(good)
        ok = not problems
        print(f"{'GREEN_OK' if ok else 'GREEN_FAIL'} G2 signing.properties 0600: {problems}")
        passed += int(ok)

        loose = parent / "loose.jks"
        loose.write_bytes(b"self-test keystore stub")
        loose.chmod(0o644)
        problems = check_keystore(loose)
        hit = any("0600" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M2 режим 0644: {problems}")
        passed += int(hit)

        missing = parent / "missing.jks"
        problems = check_keystore(missing)
        hit = any("не найден" in item for item in problems)
        print(f"{'RED_OK' if hit else 'MISS'} M3 отсутствует файл: {problems}")
        passed += int(hit)

    if passed != total:
        print(f"APK_KEYSTORE_SELF_TEST_FAIL passed={passed}/{total}", file=sys.stderr)
        return 1
    print(f"APK_KEYSTORE_SELF_TEST_PASS passed={passed}/{total}")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(description="Гейт прав доступа к APK-keystore (v66.4.1)")
    ap.add_argument(
        "--keystore",
        type=Path,
        default=None,
        help="путь к .jks (по умолчанию FRONTIERDOC_APK_KEYSTORE или путь пользователя)",
    )
    ap.add_argument("--self-test", action="store_true", help="GREEN/RED на временном каталоге")
    args = ap.parse_args()

    if args.self_test:
        return self_test()

    env_path = os.environ.get("FRONTIERDOC_APK_KEYSTORE", "").strip()
    keystore = args.keystore or (Path(env_path) if env_path else DEFAULT_KEYSTORE)
    problems = check_keystore(keystore)
    if problems:
        print(f"APK_KEYSTORE_PERMISSIONS_FAIL problems={len(problems)}")
        for item in problems:
            print("  -", item)
        return 1
    print(f"APK_KEYSTORE_PERMISSIONS_PASS keystore={keystore.expanduser()}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
