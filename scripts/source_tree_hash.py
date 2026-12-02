#!/usr/bin/env python3
"""Детерминированный хеш исходного дерева FrontierDoc для build attestation.

 tree_sha256 должен покрывать исходники и конфигурацию целиком, а не только
 UI-бандл. build_attestation.json исключён намеренно: самоссылка ломает
 подпись. Всё остальное (включая docs/ и scripts/) входит в хеш.
"""
from __future__ import annotations

import hashlib
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

EXCLUDED_DIRS = frozenset(
    {
        ".git", ".gradle", "_build", "build", "deps", "reports",
        "priv/data", "_tmp", ".venv-e2e", "node_modules", "dist",
        "__pycache__", "99. Архив", "docs/ui", "target",
    }
)
EXCLUDED_FILES = frozenset(
    {"build_attestation.json", ".DS_Store", ".gitignore", "local.properties", "manifest.toml"}
)
EXCLUDED_SUFFIXES = (".zip", ".pyc", ".png", ".jpg", ".jpeg", ".webp")
# Исключение из исключения: эти .png — часть поставки. manifest.webmanifest
# ссылается на оба, а без них PWA не устанавливается. Правило по суффиксу
# выкидывало их с v53.3.0 (Oma №593).
PNG_ALLOWED = frozenset(
    {
        "priv/ui/icons/icon-192.png",
        "priv/ui/icons/icon-512.png",
    }
)
CAP_SYNCED_ASSETS = "deploy/mobile/android/app/src/main/assets/public"
# v64.1.0: PLT-кэш dialyzer (Quality Gates #322) — бинарный артефакт сборки, не исходник.
# .gitignore держит его вне git, но упаковщик ходит по ФС и занёс 4.2 МБ в релизный ZIP.
BUILD_ARTIFACT_DIRS = ("priv/plts",)

# Артефакты вне git, обязательные в поставке. Список намеренно короткий и
# явный: каждый вход должен быть либо отслеживаемым, либо здесь с причиной.
REQUIRED_ARTIFACTS = frozenset(
    {
        "priv/ui/app.js",  # собранный Lustre-бандл, отдаётся из priv/ui (SPA)
    }
)

INCLUDED_TOP = frozenset(
    {
        "src", "lib", "test", "priv", "config", "scripts", "formal", "ui",
        "schemas", "fixtures",
        "wasm",
        "packages",
        "contracts",
        "parity_corpus.json",
        "deploy", ".github", "docs", "AGENTS.md", "SPEC.md", "DEMO_TESTING_GUIDE.md", "AGENTS.md",
        "BUILD_RULES.md", "DESIGN.md", "OPS_RUNBOOK.md",
        "LICENSE", "README.md", "CONTRIBUTING.md", "SECURITY.md", "CODEOWNERS",
        "VERSION",
        "f3.md", "mix.exs", "mix.lock", "manifest.toml", "mise.toml",
        "gleam.toml", "Dockerfile", "docker-compose.yml", "Makefile",
        "lakefile.lean", "lean-toolchain", "loadtest",
    }
)


def _git_tracked(root: Path) -> set[str] | None:
    """Пути из индекса git. None — если это не репозиторий (архив, ZIP)."""
    try:
        res = subprocess.run(
            ["git", "-C", str(root), "ls-files", "-z"],
            capture_output=True, text=True, timeout=120,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if res.returncode != 0:
        return None
    return {p for p in res.stdout.split("\0") if p}


def iter_source_files(root: Path):
    """Файлы, входящие в поставку.

    Только отслеживаемые git: иначе в tree_sha256 и в релизный ZIP попадают
    черновики (docs/tasks/, docs/release_notes_*.md), и артефакт перестаёт быть
    функцией коммита — у двух агентов с разными черновиками получаются разные
    хеш и ZIP при одном SHA ветки. Проверено: 3 untracked-файла меняли хеш с
    3bc5722a на 1a864708 и уезжали в опубликованный v66.1.1 (Oma №591).

    В архиве/ZIP без .git список берётся из файловой системы как раньше — там
    черновиков нет по определению.
    """
    tracked = _git_tracked(root)
    for top in sorted(INCLUDED_TOP):
        path = root / top
        if path.is_file():
            yield path
            continue
        if not path.is_dir():
            continue
        for file in sorted(path.rglob("*")):
            if not file.is_file():
                continue
            rel = file.relative_to(root)
            posix = rel.as_posix()
            if any(part in EXCLUDED_DIRS for part in rel.parts):
                continue
            if any(posix == ex or posix.startswith(ex + "/") for ex in EXCLUDED_DIRS if "/" in ex):
                continue
            if (rel.name in EXCLUDED_FILES or posix.endswith(EXCLUDED_SUFFIXES)) and posix not in PNG_ALLOWED:
                continue
            # v63.0.0: копия интерфейса, которую `cap sync` кладёт в Android-проект,
            # в git не отслеживается (.gitignore) и в APK попадает сборкой gradle.
            # В tree_sha256 и релизный ZIP она не входит — иначе хеш зависел бы от того,
            # была ли локально запущена `cap sync`.
            if posix == CAP_SYNCED_ASSETS or posix.startswith(CAP_SYNCED_ASSETS + "/"):
                continue
            if any(posix == d or posix.startswith(d + "/") for d in BUILD_ARTIFACT_DIRS):
                continue
            if tracked is not None and posix not in tracked:
                # Исключение: артефакты, которых нет в git, но без которых
                # поставка не работает. `priv/ui/app.js` в .gitignore:25 —
                # это собранный Lustre-бандл, который SPA отдаёт из priv/ui
                # (router.ex, app.html:53). Убрав его фильтром по git, я
                # сломал UI в ZIP: 404 на /app/static/app.js (Oma №592).
                # Берём только явный список, а не возврат обхода ФС.
                if posix not in REQUIRED_ARTIFACTS:
                    continue
            yield file


def missing_required_artifacts(root: Path) -> list[str]:
    """Обязательные артефакты, которых нет на диске.

    Allow-list в iter_source_files() работает как «пропустить», а не «обязан
    быть»: без app.js сборка проходила молча, ZIP уезжал без бандла, а
    verify_sidecars на нём оставался зелёным. Проверено ночным контролем:
    638 файлов, exit=0, ZIP без priv/ui/app.js. Поэтому отдельная проверка,
    которая падает, а не молчит (Oma №593).
    """
    return sorted(rel for rel in REQUIRED_ARTIFACTS if not (root / rel).is_file())


def source_tree_sha256(root: Path | None = None) -> str:
    root = root or ROOT
    digest = hashlib.sha256()
    for file in iter_source_files(root):
        rel = file.relative_to(root).as_posix()
        h = hashlib.sha256()
        with file.open("rb") as fh:
            for chunk in iter(lambda: fh.read(1 << 20), b""):
                h.update(chunk)
        digest.update(rel.encode("utf-8") + b"\0" + h.hexdigest().encode("ascii") + b"\n")
    return digest.hexdigest()


if __name__ == "__main__":
    print(source_tree_sha256())
