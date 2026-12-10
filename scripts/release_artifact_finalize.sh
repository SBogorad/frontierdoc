#!/usr/bin/env bash
# Финальный шаг релиза: собрать ZIP из текущего дерева, подписать, проверить.
#
# Зачем отдельный скрипт: конвейер deepseek_flash_build_verify.sh заканчивается
# аттестацией и ZIP не собирает вовсе (`grep -c zip` = 0). Поэтому «зелёный
# прогон» не гарантирует, что артефакт существует и соответствует дереву —
# ровно так ZIP v66.1.1 уехал с рассинхроном карты (Oma №588).
#
# Использование:
#   bash scripts/release_artifact_finalize.sh                             # имя из VERSION
#   bash scripts/release_artifact_finalize.sh my.zip                      # явное имя
#   bash scripts/release_artifact_finalize.sh --expected-parent-sha256 H  # пин родителя
#
# Требует: VERSION == ветка release/vX.Y.Z (проверяется гейтом).
# Безопасность (SUPPLY-ATTEST + CLEAN_WORKTREE_GUARD):
#   - fail-closed при непустом `git status --porcelain`;
#   - проверка аттестации выполняется безусловно (без ветвления по `--help`);
#   - в release-профиле (ветка release/*, RELEASE_PROFILE=1 или --require-parent-sha256)
#     обязателен 64-hex parent SHA-256.
set -euo pipefail

cd "$(dirname "$0")/.."

# RED self-test: проверка fail-closed аттестации (без сборки ZIP).
if [ "${1:-}" = "--self-test" ]; then
  python3 scripts/test_release_attestation_gate.py
  exit $?
fi

FORCE=""
OUT=""
EXPECTED_PARENT="${FRONTIERDOC_EXPECTED_PARENT_SHA256:-${EXPECTED_PARENT_SHA256:-}}"
REQUIRE_PARENT="${FRONTIERDOC_RELEASE_PROFILE:-${RELEASE_PROFILE:-0}}"

while [ "$#" -gt 0 ]; do
  case "$1" in
    --force)
      FORCE="--force"
      shift
      ;;
    --require-parent-sha256)
      REQUIRE_PARENT="1"
      shift
      ;;
    --expected-parent-sha256)
      if [ "$#" -lt 2 ]; then
        echo "RELEASE_FINALIZE_FAIL: missing_value_for_expected_parent_sha256" >&2
        exit 2
      fi
      EXPECTED_PARENT="$2"
      shift 2
      ;;
    --expected-parent-sha256=*)
      EXPECTED_PARENT="${1#*=}"
      shift
      ;;
    -*)
      echo "RELEASE_FINALIZE_FAIL: неизвестный флаг $1" >&2
      exit 2
      ;;
    *)
      if [ -z "$OUT" ]; then
        OUT="$1"
      else
        echo "RELEASE_FINALIZE_FAIL: лишний позиционный аргумент $1" >&2
        exit 2
      fi
      shift
      ;;
  esac
done

# CLEAN_WORKTREE_GUARD (fail-closed): релизный артефакт запрещено финализировать
# из грязного рабочего дерева (незакоммиченные/неотслеживаемые изменения).
CURRENT_BRANCH=""
if command -v git >/dev/null 2>&1 && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  DIRTY_STATUS="$(git status --porcelain)"
  if [ -n "$DIRTY_STATUS" ]; then
    echo "RELEASE_FINALIZE_FAIL: dirty_worktree (CLEAN_WORKTREE_GUARD)" >&2
    printf '%s\n' "$DIRTY_STATUS" | head -n 20 >&2
    exit 2
  fi
  CURRENT_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
fi
if [[ "$CURRENT_BRANCH" == release/* ]]; then
  REQUIRE_PARENT="1"
fi

VERIFY_ATT_ARGS=()
if [ -n "$EXPECTED_PARENT" ]; then
  if [[ ! "$EXPECTED_PARENT" =~ ^[0-9a-fA-F]{64}$ ]]; then
    echo "RELEASE_FINALIZE_FAIL: invalid_expected_parent_sha256 ($EXPECTED_PARENT)" >&2
    exit 2
  fi
  VERIFY_ATT_ARGS+=(--expected-parent-sha256 "$EXPECTED_PARENT")
elif [ "$REQUIRE_PARENT" = "1" ]; then
  echo "RELEASE_FINALIZE_FAIL: parent_sha256_required_in_release_profile" >&2
  exit 2
fi

if [ ! -f scripts/verify_attestation.py ]; then
  echo "RELEASE_FINALIZE_FAIL: missing_verify_attestation" >&2
  exit 2
fi

python3 -O scripts/verify_release_version.py
python3 -O scripts/verify_sidecars.py

# Безусловная проверка аттестации рабочего дерева (SUPPLY-ATTEST fail-closed):
# никогда не пропускается по коду возврата `--help` вспомогательного скрипта.
echo "[0/4] проверка аттестации (безусловно, fail-closed)"
python3 -O scripts/verify_attestation.py "${VERIFY_ATT_ARGS[@]}"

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
python3 -O scripts/build_release_zip.py "${ARGS[@]}"

echo "[2/4] гейт sidecar на собранном архиве"
python3 -O scripts/verify_sidecars.py --zip "$OUT"

# Вторая линия: аттестация внутри САМОГО архива, а не только по дереву.
# ALLOW_UNWIRED утверждал «вызывается финализатором», но без --zip гейт
# проверял рабочее дерево — подмена site/index.md внутри архива проходила
# зелёной (Oma №606).
echo "[2.1/4] аттестация внутри архива"
python3 -O scripts/verify_attestation.py --zip "$OUT" "${VERIFY_ATT_ARGS[@]}"

VERSION_TAG="v$(tr -d '[:space:]' < VERSION)"
KEY_DIR="${FRONTIERDOC_KEY_DIR:-$HOME/.config/frontier_doc}"
SIG="${OUT}.sig.json"

echo "[3/4] подпись zed, затем co-sign droid"
python3 -O scripts/sign_zip_detached.py sign \
  --zip "$OUT" --version "$VERSION_TAG" \
  --signer zed --key "$KEY_DIR/zed_ed25519.key" --out "$SIG"
python3 -O scripts/sign_zip_detached.py co-sign \
  --zip "$OUT" --sig "$SIG" \
  --signer droid --key "$KEY_DIR/droid_ed25519.key"

echo "[4/4] проверка подписи (min-signers 2)"
python3 -O scripts/sign_zip_detached.py verify \
  --zip "$OUT" --sig "$SIG" --keys config/agent_keys.json --min-signers 2

echo "RELEASE_ARTIFACT_OK $OUT"
