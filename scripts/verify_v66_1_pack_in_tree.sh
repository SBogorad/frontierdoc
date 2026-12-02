#!/bin/sh
# Проверка пакета «Архимеда» v2_1 в дереве продукта.
#
# Зачем обёртка: scripts/verify_v66_1_archimedes_pack.py — это проверка
# ЦЕЛОСТНОСТИ ПАКЕТА и по контракту допускает ровно 11 файлов в packages/
# (5 src + 6 test, без gleam.toml). В рабочем дереве рядом лежат производные
# файлы `gleam test` — build/ и manifest.toml, — которые к пакету не относятся.
# Поэтому гейт гоняется на чистой копии: без build/ и без manifest.toml.
#
# Запуск: sh scripts/verify_v66_1_pack_in_tree.sh [корень_репо]
set -eu

ROOT=${1:-$(cd "$(dirname "$0")/.." && pwd)}
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/scripts"
cp -r "$ROOT/packages" "$WORK/packages"
find "$WORK/packages" -name build -type d -prune -exec rm -rf {} +
find "$WORK/packages" -name manifest.toml -type f -delete
cp "$ROOT/scripts/verify_v66_1_archimedes_pack.py" "$ROOT/scripts/audit_constants_table.py" "$WORK/scripts/"
cp "$ROOT/contracts/archimedes_v66_1_pack_manifest.json" "$WORK/manifest.json"

cd "$WORK"
python3 scripts/verify_v66_1_archimedes_pack.py
