#!/usr/bin/env bash
# Воспроизводимая сборка фронтенда УКЛАД на Gleam + Lustre 5 -> priv/ui/lustre/
# Требует установленного компилятора gleam в CI / среде сборки (Zed / Гермес).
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
echo "LUSTRE_BUILD_OK out=${OUT_DIR}"
