#!/usr/bin/env bash
# Воспроизводимая сборка фронтенда УКЛАД на Gleam + Lustre 5 -> priv/ui/lustre/
# По факту живого прогона Гермеса (lustre_build3.log): lustre/dev build --minify
# выпускает priv/ui/lustre/frontierdoc_ui.js (~92 КБ) через system Bun.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PKG_DIR="${ROOT_DIR}/packages/ui_lustre"
OUT_DIR="${ROOT_DIR}/priv/ui/lustre"

if ! command -v gleam >/dev/null 2>&1; then
  echo "LUSTRE_BUILD_ERROR: gleam binary not found in PATH" >&2
  exit 1
fi

cd "${PKG_DIR}"
gleam deps download
gleam build --target javascript --warnings-as-errors
gleam test --target javascript

mkdir -p "${OUT_DIR}"
gleam run -m lustre/dev build --minify --outdir=../../priv/ui/lustre --no-html=true

# Определяем фактическое имя собранного бандла (канонично frontierdoc_ui.js, fallback frontierdoc_ui.mjs)
BUNDLE_FILE=""
if [[ -f "${OUT_DIR}/frontierdoc_ui.js" ]]; then
  BUNDLE_FILE="frontierdoc_ui.js"
elif [[ -f "${OUT_DIR}/frontierdoc_ui.mjs" ]]; then
  BUNDLE_FILE="frontierdoc_ui.mjs"
else
  echo "LUSTRE_BUILD_ERROR: expected ${OUT_DIR}/frontierdoc_ui.js not found" >&2
  exit 1
fi

# Генерируем build_manifest.json (ADR-012 §4) с SHA-256 и версионированным путём ?v=<sha256_12>
BUNDLE_SHA="$(python3 - "${OUT_DIR}/${BUNDLE_FILE}" "${OUT_DIR}/build_manifest.json" "${BUNDLE_FILE}" << 'PYEOF'
import hashlib, json, sys
from pathlib import Path

bundle_path = Path(sys.argv[1])
manifest_path = Path(sys.argv[2])
bundle_file = sys.argv[3]
data = bundle_path.read_bytes()
sha256 = hashlib.sha256(data).hexdigest()
short_sha = sha256[:12]
public_path = f"/app/static/lustre/{bundle_file}"
payload = {
    "schema_version": "frontierdoc_lustre_build_manifest_v1",
    "bundle_file": bundle_file,
    "public_path": public_path,
    "versioned_path": f"{public_path}?v={short_sha}",
    "sha256": sha256,
    "bytes": len(data),
}
manifest_path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
print(sha256)
PYEOF
)"

echo "LUSTRE_BUILD_OK out=${OUT_DIR} bundle=${BUNDLE_FILE} sha256=${BUNDLE_SHA}"
