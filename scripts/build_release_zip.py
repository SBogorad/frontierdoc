#!/usr/bin/env python3
"""Детерминированная сборка release-архива FrontierDoc.

Набор файлов совпадает с тем, что покрывает `source_tree_hash.py`, плюс корневые
публичные документы (LICENSE, README.md, CONTRIBUTING.md, SECURITY.md). Поэтому
`tree_sha256`, посчитанный по распакованному архиву, равен значению в
`build_attestation.json`.

Даты внутри архива фиксированы (SOURCE_DATE_EPOCH или 1980-01-01), порядок записей
отсортирован, права фиксированы — повторная сборка даёт тот же SHA-256.

Хеш самого архива внутрь архива не пишется: публикуйте его рядом отдельным файлом
`<имя>.zip.sha256` (см. `--write-sha256`).
"""
from __future__ import annotations

import argparse
import hashlib
import os
import sys
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from source_tree_hash import (  # noqa: E402
    REQUIRED_ARTIFACTS,
    iter_source_files,
    missing_required_artifacts,
    write_manifest,
)

ROOT = Path(__file__).resolve().parent.parent
PREFIX = "frontier-doc-cursus-publicus"
EXTRA_TOP_FILES = ("LICENSE", "README.md", "CONTRIBUTING.md", "SECURITY.md", "AGENTS.md", "BUILD_RULES.md", "DESIGN.md", "OPS_RUNBOOK.md", "build_attestation.json")
DEFAULT_EPOCH = 315532800  # 1980-01-01T00:00:00Z — минимальная дата ZIP


def collect_files() -> list[tuple[Path, str]]:
    entries: dict[str, Path] = {}
    for path in iter_source_files(ROOT):
        entries[path.relative_to(ROOT).as_posix()] = path
    # Манифест состава: без .git tree_sha256 из архива невоспроизводим, потому
    # что фильтр по индексу не работает и в хеш лезут сгенерированные файлы.
    # Список фиксирует ровно то, что вошло в хеш при сборке (Oma №595).
    # Манифест ПИШЕТСЯ здесь, а не берётся с диска: на чистом worktree его нет,
    # а без него verify_attestation --zip отказывает — гейт был бы всегда
    # красным. В архив кладём не сам файл, а его байты: файл на диске не
    # должен влиять на состав (Oma №596).
    manifest_bytes = write_manifest(ROOT).read_bytes()
    for name in EXTRA_TOP_FILES:
        path = ROOT / name
        if path.is_file():
            entries[name] = path
    # site/ больше НЕ добавляется отдельным rglob-циклом: он уже входит через
    # iter_source_files (INCLUDED_TOP), а цикл обходил файловую систему мимо
    # git-фильтра. Проверено: untracked site/_oma_probe2.md попадал в ZIP, но
    # отсутствовал в TREE_MANIFEST — состав поставки переставал совпадать с
    # хешем, ровно тот класс, который мы закрывали (Oma №606).
    return [(entries[rel], rel) for rel in sorted(entries)]


def build(destination: Path) -> tuple[int, str]:
    epoch = int(os.environ.get("SOURCE_DATE_EPOCH", DEFAULT_EPOCH))
    if epoch < DEFAULT_EPOCH:
        epoch = DEFAULT_EPOCH
    entries = collect_files()
    # Проверяем по СОСТАВУ списка, а не по файловой системе: файл может лежать
    # на диске и всё равно не попасть в список (именно так пропал app.js в
    # b71ac33 — проверка по ФС говорила «есть», а ZIP уходил без бандла).
    listed = {rel for _, rel in entries}
    missing = sorted(rel for rel in REQUIRED_ARTIFACTS if rel not in listed)
    if missing:
        print(
            "REQUIRED_ARTIFACT_MISSING: " + ", ".join(missing) +
            " — бандл собирается bun из ui/build; без него SPA отдаёт 404 "
            "(router.ex, app.html:53). Соберите: gleam build --target javascript "
            "&& bun build frontier_ui/frontier_ui.mjs --outfile=priv/ui/app.js "
            "--target=browser --minify",
            file=sys.stderr,
        )
        return 2
    destination.parent.mkdir(parents=True, exist_ok=True)

    # Манифест ПИШЕТСЯ при сборке, а не берётся с диска: на чистом worktree его
    # нет, а без него verify_attestation --zip отказывает — гейт был бы всегда
    # красным. Байты берём из write_manifest, а не из файла на диске, чтобы
    # состав архива не зависел от содержимого рабочей папки (Oma №596).
    manifest_data = write_manifest(ROOT).read_bytes()
    with zipfile.ZipFile(destination, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        m_info = zipfile.ZipInfo(f"{PREFIX}/TREE_MANIFEST.txt", date_time=(1980, 1, 1, 0, 0, 0))
        m_info.compress_type = zipfile.ZIP_DEFLATED
        m_info.external_attr = 0o644 << 16
        m_info.create_system = 3
        archive.writestr(m_info, manifest_data, compresslevel=9)
        for path, rel in entries:
            info = zipfile.ZipInfo(f"{PREFIX}/{rel}", date_time=(1980, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.external_attr = 0o644 << 16
            info.create_system = 3
            archive.writestr(info, path.read_bytes(), compresslevel=9)
    digest = hashlib.sha256(destination.read_bytes()).hexdigest()
    return len(entries) + 1, digest


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument(
        "--output",
        default=None,
        help=(
            "Путь к архиву. По умолчанию — frontier_doc_open_enterprise_v<X_Y_Z>_russian_ui.zip, "
            "где версия берётся из VERSION (раньше здесь был литерал v53_3_2: архив "
            "собирался с чужим номером, если флаг не передавали — Oma №588)"
        ),
    )
    ap.add_argument(
        "--force",
        action="store_true",
        help="Перезаписать существующий архив (по умолчанию отказ: он может быть подписан)",
    )
    ap.add_argument(
        "--write-sha256",
        action="store_true",
        help="Записать рядом файл <архив>.sha256",
    )
    args = ap.parse_args()

    output = args.output
    if output is None:
        version = (ROOT / "VERSION").read_text(encoding="utf-8").strip().replace(".", "_")
        output = f"frontier_doc_open_enterprise_v{version}_russian_ui.zip"
    destination = Path(output)
    if not destination.is_absolute():
        destination = ROOT / destination

    # Не перезаписывать существующий подписанный артефакт молча. Проверено на
    # себе: прогон финализатора на ветке v66.1.2 с VERSION=66.1.1 собрал файл
    # с именем ОПУБЛИКОВАННОГО v66.1.1 и затёр подписанный архив (Oma №590).
    # Ночной контроль восстановил его из копии, но корень был здесь.
    if destination.exists() and not args.force:
        print(
            f"REFUSE_OVERWRITE: {destination.name} уже существует "
            f"({destination.stat().st_size} Б). Это может быть подписанный артефакт. "
            f"Пересоберите с --force, если уверены.",
            file=sys.stderr,
        )
        return 2

    built = build(destination)
    if isinstance(built, int):
        return built  # REQUIRED_ARTIFACT_MISSING уже напечатан в build()
    count, digest = built
    size = destination.stat().st_size
    print(f"✅ {destination.name}: {count} файлов, {size} байт, sha256={digest}")
    if args.write_sha256:
        sidecar = destination.with_name(destination.name + ".sha256")
        sidecar.write_text(f"{digest}  {destination.name}\n", encoding="utf-8")
        print(f"✅ {sidecar.name}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
