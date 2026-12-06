#!/usr/bin/env python3
"""Проверка всех sidecar-файлов карты: байты должны совпадать с записанным хешем.

Почему отдельный гейт: релиз v66.1.1 уехал с `imperial-map.html` = 59e46a78, а
рядом `imperial-map.html.sha256` = 7d068daf от прежней копии. Ни `check_architecture_gates.py`,
ни распаковка ZIP этого не ловили — приёмка проверяла подпись и tree_sha256, но не
внутреннюю согласованность карты. Здесь проверяется ровно она.

Работает и по дереву, и по ZIP:

    python3 scripts/verify_sidecars.py                    # дерево
    python3 scripts/verify_sidecars.py --zip release.zip  # архив
"""
from __future__ import annotations

import argparse
import hashlib
import sys
import tempfile
import zipfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from zip_safe_extract import safe_extract  # noqa: E402

# Все данные карты и витрины, у которых есть sidecar. Список шире карты
# намеренно: рассинхрон возможен у любого файла, а не только у HTML.
REQUIRED_ARTIFACTS = (
    "priv/ui/app.js",
    # Витрина: 12 файлов site/ уезжали в ZIP без контроля. Проверяем, что
    # они в поставке — потеря витрины не должна быть тихой (Oma №598).
    "site/index.md",
    "site/releases.md",
    "site/_config.yml",
)

TARGETS = (
    "priv/ui/map/imperial-map.html",
    "deploy/mobile/public/app/static/map/imperial-map.html",
    "priv/ui/map/decree_links.json",
    "priv/ui/map/gubernias_light.json",
    "priv/ui/map/railways_compact.json",
    "deploy/mobile/public/app/static/map/decree_links.json",
    "deploy/mobile/public/app/static/map/gubernias_light.json",
    "deploy/mobile/public/app/static/map/railways_compact.json",
    "priv/ui/imperial_showcase_texts_v64.json",
)

# Пары «источник ↔ зеркало для APK»: обязаны совпадать побайтово.
MIRROR_PAIRS = (
    ("priv/ui/map/imperial-map.html", "deploy/mobile/public/app/static/map/imperial-map.html"),
    ("priv/ui/map/decree_links.json", "deploy/mobile/public/app/static/map/decree_links.json"),
    ("priv/ui/map/gubernias_light.json", "deploy/mobile/public/app/static/map/gubernias_light.json"),
    ("priv/ui/map/railways_compact.json", "deploy/mobile/public/app/static/map/railways_compact.json"),
)


def check_pair(root: Path, rel: str) -> list[str]:
    """Сверить файл и его .sha256. Возвращает список проблем."""
    problems: list[str] = []
    page = root / rel
    side = root / (rel + ".sha256")
    if not page.is_file():
        return [f"{rel}: файла нет"]
    if not side.is_file():
        return [f"{rel}.sha256: файла нет"]
    recorded = side.read_text(encoding="utf-8").split()
    if not recorded:
        return [f"{rel}.sha256: пустой"]
    want = recorded[0].lower()
    got = hashlib.sha256(page.read_bytes()).hexdigest()
    if want != got:
        problems.append(
            f"{rel}: sidecar {want[:16]}… != фактических {got[:16]}… "
            f"(размер {page.stat().st_size} Б)"
        )
    return problems


def check_tree(root: Path) -> list[str]:
    problems: list[str] = []
    # Обязательные артефакты проверяются и здесь: гейт sidecar на ZIP был
    # зелёным на архиве без priv/ui/app.js, потому что смотрел только карту
    # и данные (Oma №594). Без бандла SPA отдаёт 404.
    for rel in REQUIRED_ARTIFACTS:
        if not (root / rel).is_file():
            problems.append(f"{rel}: обязательный артефакт отсутствует в поставке")
    for rel in TARGETS:
        problems += check_pair(root, rel)
    # Копии обязаны быть побайтово равны: APK собирается из зеркала.
    for a_rel, b_rel in MIRROR_PAIRS:
        a = root / a_rel
        b = root / b_rel
        if a.is_file() and b.is_file() and a.read_bytes() != b.read_bytes():
            problems.append(f"{a_rel} и зеркало {b_rel} расходятся побайтово")
    return problems


def check_zip(path: Path) -> list[str]:
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(path) as z:
            names = z.namelist()
            tops = {n.split("/")[0] for n in names if "/" in n}
            if len(tops) != 1:
                return [f"{path.name}: ожидался один корневой каталог, найдено {sorted(tops)[:3]}"]
            safe_extract(path, tmp)
        return check_tree(Path(tmp) / next(iter(tops)))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--zip", type=Path, default=None, help="проверить распакованный ZIP")
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = ap.parse_args()

    problems = check_zip(args.zip) if args.zip else check_tree(args.root)
    if problems:
        print("SIDECARS_FAIL")
        for p in problems:
            print("  -", p)
        return 1
    print(f"SIDECARS_OK: {len(TARGETS)} файлов, {len(MIRROR_PAIRS)} пар зеркал совпадают побайтово, все sidecar сходятся с байтами")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
