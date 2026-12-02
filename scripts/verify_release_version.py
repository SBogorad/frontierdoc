#!/usr/bin/env python3
"""VERSION обязан совпадать с релизной веткой и будущим тегом.

Почему: ветка `release/v66.1.2` несла `VERSION` = 66.1.1, и прогон выпустил бы
артефакт `v66.1.1` из кода, помеченного как 66.1.2. Подпись подтвердила бы байты,
но номер в артефакте не соответствовал бы ветке — и это не поймал ни один гейт.

Правило: если текущая ветка называется `release/vX.Y.Z`, то `VERSION` == X.Y.Z.
На других ветках (main, feat/*) проверка не применяется: там номер задаётся
релизной веткой, а не рабочим деревом.
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BRANCH_RE = re.compile(r"^release/v(\d+\.\d+\.\d+)$")


def current_branch(root: Path) -> str | None:
    """Имя ветки. В CI checkout даёт detached HEAD, поэтому сначала окружение.

    Без этого гейт в CI был no-op: `actions/checkout@v4` без `ref` даёт
    detached HEAD, скрипт печатал SKIP и выходил 0 при заведомо неверном
    VERSION. Защита была, но не исполнялась — тот же тихий зелёный, из-за
    которого уехал v66.1.1 (Oma №586, найдено ночным контролем).
    """
    for env in ("GITHUB_REF_NAME", "CI_COMMIT_REF_NAME", "BRANCH_NAME"):
        value = os.environ.get(env, "").strip()
        if value and value != "HEAD":
            return value
    try:
        res = subprocess.run(
            ["git", "-C", str(root), "rev-parse", "--abbrev-ref", "HEAD"],
            capture_output=True, text=True, timeout=30,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0:
        return None
    name = res.stdout.strip()
    return "" if name == "HEAD" else name  # detached -> пропускаем


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else ROOT
    version_file = root / "VERSION"
    if not version_file.is_file():
        print("RELEASE_VERSION_FAIL: нет файла VERSION")
        return 1
    version = version_file.read_text(encoding="utf-8").strip()

    branch = current_branch(root)
    if branch is None:
        print(f"RELEASE_VERSION_SKIP: git недоступен (версия {version})")
        return 0
    if branch == "":
        # В CI молча пропускать нельзя: именно так гейт стал no-op.
        # Локально detached HEAD бывает законно (проверка тега), там SKIP.
        if os.environ.get("CI") or os.environ.get("GITHUB_ACTIONS"):
            print(
                "RELEASE_VERSION_FAIL: detached HEAD в CI и не задан "
                "GITHUB_REF_NAME — гейт не может определить ветку"
            )
            return 1
        print(f"RELEASE_VERSION_SKIP: detached HEAD (версия {version})")
        return 0

    m = BRANCH_RE.match(branch)
    if not m:
        print(f"RELEASE_VERSION_SKIP: ветка {branch!r} не релизная (версия {version})")
        return 0

    expected = m.group(1)
    if version != expected:
        print(
            f"RELEASE_VERSION_FAIL: ветка {branch} требует VERSION={expected}, "
            f"а в файле {version}"
        )
        return 1
    print(f"RELEASE_VERSION_OK: {branch} == VERSION {version}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
