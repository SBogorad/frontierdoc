#!/usr/bin/env sh
# ==============================================================================
# Запуск двух независимых приложений на Omarchy Linux (Релиз v29, POSIX sh / bash):
# 1) Приложение 1: Центральный Сервер СЭД и Монитор Процессов на http://localhost:4000
# 2) Приложение 2: Клиентское АРМ Документооборота (Отправитель/Входящие/Контроль) на http://localhost:4001
# ==============================================================================
set -eu
ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$ROOT_DIR"

echo "🚀 [1/2] Подъём Клиентского АРМ Документооборота на http://localhost:4001 ..."
python3 -m http.server 4001 --directory priv/static >/tmp/frontierdoc_client_4001.log 2>&1 &
CLIENT_PID=$!
trap 'kill "$CLIENT_PID" 2>/dev/null || true' EXIT INT TERM

echo "🚀 [2/2] Запуск Серверного узла СЭД (24 фронтира Gleam + CORS SSE /api/events/stream) на http://localhost:4000 ..."
sh ./run_web_console.sh
