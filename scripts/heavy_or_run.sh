#!/usr/bin/env bash
# Мягкая обёртка над heavy (mokevnin/heavy): машинный семафор на flock,
# который НЕ ломает офлайн-машину.
#
# Важно про терминологию (№620 Hermes): heavy — НЕ «очередь задач mise».
# Это machine-wide семафор на flock в $HEAVY_DIR/<pool>, общий для всех
# процессов хоста, а не только mise. Поэтому он оборачивает КОМАНДУ, а не
# объявляется зависимостью задачи: иначе mise запустит задачи параллельно
# внутри одного слота, и смысл семафора частично потеряется.
#
# Использование:
#   scripts/heavy_or_run.sh --pool beam mix test
#   scripts/heavy_or_run.sh --pool gleam --slots 2 gleam test
#
# Режимы отказа (конфликт №617 «Эгида» vs №620 Hermes, разрешён флагом):
#   по умолчанию — мягкий: heavy нет → команда идёт напрямую с громким
#     предупреждением (требование офлайн-совместимости, №617);
#   HEAVY_REQUIRE=1 — строгий: heavy нет → exit 78 и внятное сообщение.
#     Ставить на релизных путях, где «зелёный без семафора» обманчив.
#
# Оговорка из №617: kill -9 самого heavy освобождает слот, но НЕ убивает
# дочерний процесс. Слот снимает ОС при выходе потомка.
set -euo pipefail

POOL="${HEAVY_POOL:-default}"
SLOTS="${HEAVY_SLOTS:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --pool)  POOL="$2"; shift 2 ;;
    --slots) SLOTS="$2"; shift 2 ;;
    --)      shift; break ;;
    *)       break ;;
  esac
done

if [ $# -eq 0 ]; then
  echo "heavy_or_run: не задана команда" >&2
  exit 64
fi

# CI не выстраивается в очередь: heavy сам пропускает слот при CI=true.
if [ -n "${CI:-}" ]; then
  exec "$@"
fi

if ! command -v heavy >/dev/null 2>&1; then
  if [ "${HEAVY_REQUIRE:-0}" = "1" ]; then
    echo "heavy_or_run: HEAVY_REQUIRE=1, но heavy не найден в PATH." >&2
    echo "heavy_or_run: установите 'mise install' или снимите HEAVY_REQUIRE." >&2
    exit 78
  fi
  echo "heavy_or_run: ВНИМАНИЕ — heavy не найден, команда идёт БЕЗ очереди" >&2
  echo "heavy_or_run: для строгого режима задайте HEAVY_REQUIRE=1" >&2
  exec "$@"
fi

args=(--pool "$POOL")
[ -n "$SLOTS" ] && args+=(--slots "$SLOTS")
exec heavy "${args[@]}" -- "$@"
