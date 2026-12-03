#!/usr/bin/env bash
# Финальный шаг релиза: собрать ZIP из текущего дерева, подписать, проверить.
#
# Зачем отдельный скрипт: конвейер deepseek_flash_build_verify.sh заканчивается
# аттестацией и ZIP не собирает вовсе (`grep -c zip` = 0). Поэтому «зелёный
# прогон» не гарантирует, что артефакт существует и соответствует дереву —
# ровно так ZIP v66.1.1 уехал с рассинхроном карты (Oma №588).
#
# Использование:
#   bash scripts/release_artifact_finalize.sh            # имя из VERSION
#   bash scripts/release_artifact_finalize.sh my.zip     # явное имя
#
# Требует: VERSION == ветка release/vX.Y.Z (проверяется гейтом).
set -euo pipefail

cd "$(dirname "$0")/.."

python3 scripts/verify_release_version.py
python3 scripts/verify_sidecars.py

# Аттестация должна описывать ЭТО дерево, иначе подпись подтверждает не то,
# что мы кладём в ZIP. Гейт существовал, но вызывался только из pre-commit;
# в конвейере и CI его не было (Oma №593).
if python3 scripts/build_attestation.py --help >/dev/null 2>&1; then
  echo "[0/4] проверка аттестации"
  python3 scripts/verify_attestation.py
fi

# Разбор аргументов: --force пробрасывается в сборщик, а не трактуется как имя
# файла. Прежняя версия брала "$1" как имя, поэтому `--force` уходил в --output
# и сборка падала на "expected one argument" (найдено при пересборке v66.2.1).
FORCE=""
OUT=""
for arg in "$@"; do
  case "$arg" in
    --force) FORCE="--force" ;;
    -*) echo "RELEASE_FINALIZE_FAIL: неизвестный флаг $arg"; exit 2 ;;
    *) if [ -z "$OUT" ]; then OUT="$arg"; fi ;;
  esac
done

if [ -z "$OUT" ]; then
  V="$(tr -d '[:space:]' < VERSION | tr '.' '_')"
  OUT="frontier_doc_open_enterprise_v${V}_russian_ui.zip"
fi
ARGS=(--output "$OUT" --write-sha256)
if [ -n "$FORCE" ]; then
  ARGS+=("$FORCE")
  echo "[!] --force: существующий артефакт будет перезаписан"
fi

echo "[1/4] сборка ZIP: $OUT"
python3 scripts/build_release_zip.py "${ARGS[@]}"

echo "[2/4] гейт sidecar на собранном архиве"
python3 scripts/verify_sidecars.py --zip "$OUT"

# Вторая линия: аттестация внутри САМОГО архива, а не только по дереву.
# ALLOW_UNWIRED утверждал «вызывается финализатором», но без --zip гейт
# проверял рабочее дерево — подмена site/index.md внутри архива проходила
# зелёной (Oma №606).
echo "[2.1/4] аттестация внутри архива"
python3 scripts/verify_attestation.py --zip "$OUT"

VERSION_TAG="v$(tr -d '[:space:]' < VERSION)"
KEY_DIR="${FRONTIERDOC_KEY_DIR:-$HOME/.config/frontier_doc}"
SIG="${OUT}.sig.json"

echo "[3/4] подпись zed, затем co-sign droid"
python3 scripts/sign_zip_detached.py sign \
  --zip "$OUT" --version "$VERSION_TAG" \
  --signer zed --key "$KEY_DIR/zed_ed25519.key" --out "$SIG"
python3 scripts/sign_zip_detached.py co-sign \
  --zip "$OUT" --sig "$SIG" \
  --signer droid --key "$KEY_DIR/droid_ed25519.key"

echo "[4/4] проверка подписи (min-signers 2)"
python3 scripts/sign_zip_detached.py verify \
  --zip "$OUT" --sig "$SIG" --keys config/agent_keys.json --min-signers 2

echo "RELEASE_ARTIFACT_OK $OUT"
