#!/usr/bin/env bash
# Скрипт сборки и запуска веб-экрана FrontierDoc на http://localhost:4000 (Omarchy Linux)
set -euo pipefail

# production требует Bearer; локальная консоль явно разрешает анонимную запись.
export FRONTIERDOC_ALLOW_ANONYMOUS_API="${FRONTIERDOC_ALLOW_ANONYMOUS_API:-1}"

if command -v pacman >/dev/null 2>&1; then
  sudo pacman -S --needed --noconfirm gleam elixir erlang
fi

echo "=== Компиляция правил Gleam (Regulation-as-Code) ==="
gleam build --target erlang

echo "=== Установка пакетов Bandit и Plug и запуск веб-сервера на http://localhost:4000 ==="
mix local.hex --force
mix local.rebar --force
mix deps.get

if command -v xdg-open >/dev/null 2>&1; then
  (sleep 2 && xdg-open "http://localhost:4000") &
fi

mix run --no-halt
