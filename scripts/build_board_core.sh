#!/bin/sh
# Rebuild board-core from the Rust source checked into wasm/board-core.
# By default only builds into _tmp/ and prints hashes; use --install to refresh
# priv/ui/board-core (and then rerun the release pipeline/attestation).
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CRATE="$ROOT/wasm/board-core"
OUT="$ROOT/_tmp/board-core-build"
TARGET="$ROOT/priv/ui/board-core"

if ! command -v wasm-pack >/dev/null 2>&1; then
  echo "Нужен wasm-pack: rustup target add wasm32-unknown-unknown && cargo install wasm-pack --locked" >&2
  exit 1
fi

rm -rf "$OUT"
mkdir -p "$OUT"
(cd "$CRATE" && wasm-pack build --target web --release --out-dir "$OUT" --out-name board_core)

for name in board_core.js board_core_bg.wasm board_core.d.ts board_core_bg.wasm.d.ts; do
  if [ ! -f "$OUT/$name" ]; then
    echo "Отсутствует артефакт сборки: $name" >&2
    exit 1
  fi
done

# The Gleam FFI imports these symbols; a renamed/removed export breaks /app.
for symbol in clamp_scale snap_to_grid validate_bpmn run_bpmn \
              simulate_bpmn simulate_bpmn_seed_string export_bpmn_xml import_bpmn_xml; do
  if ! grep -q "export function $symbol" "$OUT/board_core.js"; then
    echo "Отсутствует экспорт: $symbol" >&2
    exit 1
  fi
done

sha256sum "$OUT/board_core.js" "$OUT/board_core_bg.wasm"

if [ "${1:-}" = "--install" ]; then
  mkdir -p "$TARGET"
  cp "$OUT/board_core.js" "$OUT/board_core.d.ts" "$OUT/board_core_bg.wasm" \
     "$OUT/board_core_bg.wasm.d.ts" "$TARGET/"
  echo "Установлено в $TARGET — пересоберите app.js и аттестацию"
fi
