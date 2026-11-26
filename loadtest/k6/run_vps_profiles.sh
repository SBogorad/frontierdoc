#!/usr/bin/env bash
set -euo pipefail

# Запуск нагрузочных профилей Grafana k6 для FrontierDoc.
# Запускать СТРОГО с отдельной клиентской машины (не с того же VPS, где крутится сервер!).
#
# Использование:
#   BASE_URL="https://62-113-108-70.sslip.io" API_TOKEN="..." ./loadtest/k6/run_vps_profiles.sh smoke
#   BASE_URL="https://62-113-108-70.sslip.io" API_TOKEN="..." ./loadtest/k6/run_vps_profiles.sh average

PROFILE="${1:-smoke}"
BASE_URL="${BASE_URL:-http://127.0.0.1:4000}"
API_TOKEN="${API_TOKEN:-}"
OUT_DIR="${OUT_DIR:-./k6_reports}"

if ! command -v k6 >/dev/null 2>&1; then
  echo "Ошибка: Grafana k6 не установлен. Установите k6: https://grafana.com/docs/k6/latest/set-up/install-k6/" >&2
  exit 1
fi

if [[ -z "${API_TOKEN}" ]]; then
  echo "Ошибка: задайте API_TOKEN (Bearer-токен из .env), иначе POST-маршруты вернут 401 (fail-closed)." >&2
  exit 2
fi

mkdir -p "${OUT_DIR}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
SUMMARY_FILE="${OUT_DIR}/k6_${PROFILE}_${STAMP}.json"

echo "=== Запуск Grafana k6 | профиль=${PROFILE} | цель=${BASE_URL} ==="
BASE_URL="${BASE_URL}" API_TOKEN="${API_TOKEN}" PROFILE="${PROFILE}" \
  k6 run --summary-export="${SUMMARY_FILE}" "$(dirname "$0")/frontierdoc_everyday_work.js"

echo "Готово. JSON-отчёт сохранён в: ${SUMMARY_FILE}"
