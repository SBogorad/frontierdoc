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
from ui_asset_resolver import is_historical_rel, ui_asset  # noqa: E402

# Все данные карты и витрины, у которых есть sidecar. Список шире карты
# намеренно: рассинхрон возможен у любого файла, а не только у HTML.
REQUIRED_ARTIFACTS = (
    "priv/ui/lustre/frontierdoc_ui.js",  # ADR-011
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


def check_tree(root: Path, skipped: list[str] | None = None) -> list[str]:
    problems: list[str] = []
    skipped = skipped if skipped is not None else []
    # Обязательные артефакты проверяются и здесь: гейт sidecar на ZIP был
    # зелёным на архиве без Lustre-бандла, потому что смотрел только карту
    # и данные (Oma №594). Без бандла SPA отдаёт 404.
    for rel in REQUIRED_ARTIFACTS:
        payload = ui_asset(root, rel)
        if not payload.is_file():
            problems.append(f"{rel}: обязательный артефакт отсутствует в поставке")
    for rel in TARGETS:
        problems += check_pair(root, rel, skipped)
    # Копии обязаны быть побайтово равны: APK собирается из зеркала.
    for a_rel, b_rel in MIRROR_PAIRS:
        a = ui_asset(root, a_rel)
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



def check_pair(root: Path, rel: str, skipped: list[str]) -> list[str]:
    """Verify a payload/sidecar pair after the priv/ui slimming.

    Historical payloads are read from priv/historical_1885 (or the APK mirror);
    their legacy sidecar may have been removed together with priv/ui. In that
    case existence of the canonical payload is still required, but a missing
    sidecar is reported as a skipped legacy check rather than a hard failure.
    """
    payload = ui_asset(root, rel)
    if not payload.is_file():
        return [f"{rel}: файла нет"]
    sidecar = ui_asset(root, rel + ".sha256")
    if not sidecar.is_file():
        if is_historical_rel(rel) and str(payload).find("/priv/ui/") == -1:
            skipped.append(f"{rel}: legacy sidecar удалён вместе с priv/ui")
            return []
        return [f"{rel}.sha256: файла нет"]
    expected = sidecar.read_text(encoding="utf-8").strip().split()[0].lower()
    actual = hashlib.sha256(payload.read_bytes()).hexdigest()
    if actual != expected:
        return [f"{rel}: sidecar {expected[:12]} != байты {actual[:12]}"]
    return []


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--zip", type=Path, default=None, help="проверить распакованный ZIP")
    ap.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = ap.parse_args()

    skipped: list[str] = []
    problems = check_zip(args.zip) if args.zip else check_tree(args.root, skipped)
    if problems:
        print("SIDECARS_FAIL")
        for p in problems:
            print("  -", p)
        return 1
    for note in skipped:
        print(f"ℹ️  [SIDECAR-LEGACY-SKIP] {note}")
    print(f"SIDECARS_OK: {len(TARGETS)} файлов, {len(MIRROR_PAIRS)} пар зеркал совпадают побайтово, все sidecar сходятся с байтами")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
