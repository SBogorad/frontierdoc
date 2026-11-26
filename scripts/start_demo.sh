#!/usr/bin/env sh
set -eu

# production требует Bearer; локальный демо-стенд явно разрешает анонимную запись.
export FRONTIERDOC_ALLOW_ANONYMOUS_API="${FRONTIERDOC_ALLOW_ANONYMOUS_API:-1}"

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export PORT="${PORT:-4000}"
export FRONTIER_STORAGE="${FRONTIER_STORAGE:-ets}"

echo "=== Запуск демо-стенда FrontierDoc (хранилище: $FRONTIER_STORAGE, порт: $PORT) ==="
echo "Локально:        http://localhost:${PORT}/app"

# Сетевой адрес: чтобы открыть стенд с телефона или второго ПК (LAN / Tailscale).
LAN_IP=""
if command -v ip >/dev/null 2>&1; then
  LAN_IP=$(ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1); exit}')
fi
[ -z "$LAN_IP" ] && command -v hostname >/dev/null 2>&1 && LAN_IP=$(hostname -I 2>/dev/null | awk '{print $1}')

if [ -n "$LAN_IP" ]; then
  echo "По сети:         http://${LAN_IP}:${PORT}/app"
fi

TS_IP=""
if command -v tailscale >/dev/null 2>&1; then
  TS_IP=$(tailscale ip -4 2>/dev/null | head -1)
  [ -n "$TS_IP" ] && echo "Через Tailscale: http://${TS_IP}:${PORT}/app"
fi

echo "Подсказка: сервер слушает 0.0.0.0, поэтому сетевой адрес работает без доп. настройки."
echo ""
echo "PWA на смартфоне коллег (нужен HTTPS):"
echo "  tailscale serve https / http://127.0.0.1:${PORT}"
echo "  либо deploy/Caddyfile (локальный reverse-proxy с авто-сертификатом)."
echo "  Затем открыть https://<имя>.ts.net/app и «Добавить на главный экран»."

if command -v gleam >/dev/null 2>&1; then
  gleam build --target erlang >/dev/null
fi

exec mix run --no-halt
