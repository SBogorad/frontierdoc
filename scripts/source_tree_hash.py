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
        "__pycache__", "99. Архив", "docs/ui", "target", ".cache",
    }
)
EXCLUDED_FILES = frozenset(
    {"build_attestation.json", ".DS_Store", ".gitignore", "local.properties"}
)
# Исключение по ИМЕНИ "manifest.toml" выкидывало из ZIP lock-файлы пакетов
# (packages/*/manifest.toml) — а они обязательны для воспроизводимой сборки
# (AGENTS.md §6.7) и нужны верификатору пакета, который сверяет состав файлов.
# Оставляем точное исключение только для сгенерированного UI-манифеста.
# ADR-011: ui/manifest.toml retired; canonical lock lives in packages/ui_lustre/.
EXCLUDED_PATHS = frozenset({"ui/manifest.toml"})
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
        "priv/ui/lustre/frontierdoc_ui.js",  # ADR-011: каноничный Lustre-бандл (SPA)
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
        "deploy", ".github", "docs", "site", "AGENTS.md", "SPEC.md", "DEMO_TESTING_GUIDE.md", "AGENTS.md",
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
    tracked = {p for p in res.stdout.split("\0") if p}
    # git -C <вложенный каталог> отвечает от РОДИТЕЛЬСКОГО репозитория: для
    # распакованного ZIP внутри рабочей копии он вернёт список чужого дерева
    # (25 корневых файлов вместо 628). Проверяем, что репозиторий именно здесь.
    if tracked:
        try:
            top = subprocess.run(
                ["git", "-C", str(root), "rev-parse", "--show-toplevel"],
                capture_output=True, text=True, timeout=30,
            ).stdout.strip()
        except (OSError, subprocess.SubprocessError):
            return None
        if Path(top).resolve() != Path(root).resolve():
            return None
    return tracked or None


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
    # Без .git (ZIP, git archive) источник истины — манифест: он фиксирует ровно
    # тот состав, что вошёл в хеш при сборке. Обход ФС в архиве даёт другой
    # набор (сгенерированные Android-ассеты, отсутствующие .github и config).
    if tracked is None:
        manifest = _manifest_files(root)
        if manifest:
            for f in manifest:
                yield f
            return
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
            if posix in EXCLUDED_PATHS:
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
                # поставка не работает. ADR-011: каноничный бандл —
                # priv/ui/lustre/frontierdoc_ui.js (old priv/ui/app.js retired).
                # Убрав его фильтром по git, я сломал UI в ZIP (Oma №592).
                # Берём только явный список, а не возврат обхода ФС.
                if posix not in REQUIRED_ARTIFACTS:
                    continue
            yield file


MANIFEST_NAME = "TREE_MANIFEST.txt"


def write_manifest(root: Path, out: Path | None = None) -> Path:
    """Записать список файлов, вошедших в хеш.

    Нужен для проверки tree_sha256 из ZIP: в архиве нет .git, фильтр по индексу
    не работает, и без списка хеш заведомо разойдётся с релизным.
    """
    out = out or (root / MANIFEST_NAME)
    # Порядок ОБХОДА, а не sorted(): source_tree_sha256() хеширует именно в нём,
    # а _manifest_files() отдаёт строки как есть. С sorted() хеш архива
    # расходился с деревом (ab3ce202 вместо 3879eeef, Oma №596).
    files = [p.relative_to(root).as_posix() for p in iter_source_files(root)]
    out.write_text("\n".join(files) + "\n", encoding="utf-8")
    return out


def _manifest_files(root: Path) -> list[Path]:
    mf = root / MANIFEST_NAME
    if not mf.is_file():
        return []
    result = []
    for line in mf.read_text(encoding="utf-8").splitlines():
        rel = line.strip()
        if not rel:
            continue
        f = root / rel
        if f.is_file():
            result.append(f)
    return result


def missing_required_artifacts(root: Path) -> list[str]:
    """Обязательные артефакты, которых нет на диске.

    Allow-list в iter_source_files() работает как «пропустить», а не «обязан
    быть»: без бандла сборка проходила молча, ZIP уезжал без UI, а
    verify_sidecars на нём оставался зелёным. ADR-011: требуемый путь —
    priv/ui/lustre/frontierdoc_ui.js. Поэтому отдельная проверка,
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
