#!/usr/bin/env bash
# Единый скрипт запуска на ноутбуке с Omarchy Linux (Arch Linux)
set -euo pipefail

echo "=== [1/4] Проверка и установка пакетов Gleam, Elixir, Erlang и GitHub CLI в Omarchy Linux ==="
if command -v pacman >/dev/null 2>&1; then
  sudo pacman -S --needed --noconfirm gleam elixir erlang github-cli git
fi

echo "=== [2/4] Запуск эталонных тестов ядра Gleam (Regulation-as-Code) ==="
gleam test
gleam build --target erlang

echo "=== [3/4] Сборка оркестратора Elixir и проверка рассылки по виртуальным провинциям ==="
mix local.hex --force
mix local.rebar --force
mix deps.get
mix compile --warnings-as-errors
mix test

echo "=== [4/4] Готовность к созданию открытого репозитория GitHub и задач для OpenClaw ==="
echo "Все эталонные тесты пройдены успешно!"
echo "Чтобы создать публичный репозиторий в вашем GitHub и загрузить задачи Issues, выполните:"
echo "  gh auth login   # (если еще не авторизованы)"
echo "  ./create_github_issues.sh"
