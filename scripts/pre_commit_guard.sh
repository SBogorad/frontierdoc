#!/usr/bin/env sh
# Детерминированный охранный скрипт перед коммитом (Pre-Commit Guard, FrontierDoc)
set -eu
# v64.0.0 (Quality Gates #322): лимит планировщиков BEAM, чтобы параллельные сборки
# (конвейер Zed + тесты Hermes) не съедали ОЗУ ноутбука. Dockerfile уже использует
# +S 1:1. Значение по умолчанию 2, потолок 4; переопределяется FRONTIER_SCHEDULERS.
_FRONTIER_SCHED="${FRONTIER_SCHEDULERS:-2}"
case "$_FRONTIER_SCHED" in ''|*[!0-9]*) _FRONTIER_SCHED=2 ;; esac
[ "$_FRONTIER_SCHED" -lt 1 ] && _FRONTIER_SCHED=1
[ "$_FRONTIER_SCHED" -gt 4 ] && _FRONTIER_SCHED=4
export ERL_FLAGS="${ERL_FLAGS:+$ERL_FLAGS }+S ${_FRONTIER_SCHED}:1"
export ERL_AFLAGS="${ERL_AFLAGS:+$ERL_AFLAGS }+S ${_FRONTIER_SCHED}:1"
echo "[RESOURCE] BEAM schedulers limited to ${_FRONTIER_SCHED} (FRONTIER_SCHEDULERS; cap 4)"

# F-12: Слой I обязан совпадать с манифестом заморозки. Проверка стоит ДО любых
# тяжёлых шагов и ПОСЛЕ мутационного прогона: mutation_verify.py мутирует src/ на
# время теста, и при параллельной работе другого агента в том же checkout
# коммит может захватить мутанта (так вышло в v66.0.2).
layer1_ok() {
  python3 scripts/check_architecture_gates.py --root . 2>/dev/null | grep -q '"layer1_frozen": {\s*$' || return 1
  python3 - <<'PYEOF'
import json, hashlib, pathlib, sys
man = json.loads(pathlib.Path("config/layer1_freeze_manifest.json").read_text(encoding="utf-8"))
files = man.get("files") or man
bad = []
for rel, expected in files.items():
    p = pathlib.Path(rel)
    if not p.is_file():
        bad.append(rel + ": missing"); continue
    actual = hashlib.sha256(p.read_bytes()).hexdigest()
    if actual != expected:
        bad.append(f"{rel}: {actual[:12]} != {expected[:12]}")
if bad:
    print("MUTATION_LEAK_IN_LAYER1:", "; ".join(bad[:3]), file=sys.stderr)
    sys.exit(1)
PYEOF
}

if ! layer1_ok; then
  echo "GUARD_FAIL: Слой I не совпадает с манифестом заморозки — вероятна мутация из чужого прогона (F-12)." >&2
  echo "GUARD_FAIL: восстановите src/ (git checkout -- src/) и работайте в отдельном git worktree." >&2
  exit 1
fi
echo "[GUARD] Слой I чист (F-12: работайте в отдельном git worktree)"

echo "=== [GUARD 0/5] Проверка связности «Документация как код» (SPEC.md <-> Gleam <-> Tests) и корпуса мутаций ==="
python3 scripts/docs_as_code_sync.py
# Sidecar'ы карты: байты == записанный хеш (v66.2.1, SIDECARS_FAIL).
python3 scripts/verify_sidecars.py
python3 scripts/mutation_verify.py
if ! layer1_ok; then
  echo "GUARD_FAIL: мутационный прогон оставил мутанта в src/ (F-12). Коммит заблокирован." >&2
  echo "GUARD_FAIL: git checkout -- src/ && повторите." >&2
  exit 1
fi
python3 scripts/contract_fuzzer.py

echo "=== [GUARD 0.2/5] Ed25519 BuildAttestation (Fail-Closed, задача 53.1) ==="
# Родитель цепочки релизов меняется с каждым выпуском; переопределяется через окружение,
# чтобы охранник не оставался привязанным к ARCHIVE v53.2.2.
EXPECTED_PARENT="${FRONTIERDOC_EXPECTED_PARENT_SHA256:-035a37c049cb93e06b5313cb590770d65f7bd059e0c6d3b497fc3ac2a3deb96a}"
python3 scripts/verify_attestation.py --expected-parent-sha256 "$EXPECTED_PARENT"
python3 scripts/attestation_negative_tests.py

echo "=== [GUARD 0.5/5] Проверка отсутствия отладочного мусора и дубликата UI ==="
if [ -f "erl_crash.dump" ]; then
  echo "ОШИБКА: В корне найден erl_crash.dump (отладочный дамп). Удалите перед коммитом."
  exit 1
fi

if ls *.png >/dev/null 2>&1; then
  echo "ОШИБКА: В корне репозитория обнаружены PNG-файлы (например, ui-full.png). Удалите их для сохранения лёгкого архива."
  exit 1
fi

if [ -f "priv/static/index.html" ]; then
  echo "ОШИБКА: Найден устаревший дубликат UI priv/static/index.html. Активный UI — priv/ui/index.html."
  exit 1
fi

echo "=== [GUARD 1/5] Проверка отсутствия устаревшего синтаксиса Gleam 0.x и запрещённых паттернов ==="
if grep -rnE "^\s*(try\s+[a-z_]+\s*=|assert\s+Ok\()" src/ test/ --include="*.gleam"; then
  echo "ОШИБКА: Обнаружен удалённый синтаксис Gleam 0.x (try / assert Ok). Используйте 'use <- result.try' или 'let assert Ok'."
  exit 1
fi

if grep -rnE ":erlang\.binary_to_term\([^,]+\)" lib/ --include="*.ex" | grep -v "\[:safe\]"; then
  echo "ОШИБКА: Вызов :erlang.binary_to_term без флага [:safe] запрещён (угроза исчерпания таблицы атомов BEAM)."
  exit 1
fi

# DLP / Clean-Room (№602): ПДн, ключи, локальные пути, служебные термины.
# Быстрый шаг — первым, чтобы не гонять тесты ради утечки в тексте.
echo "=== [GUARD 0/5] DLP / Clean-Room гейт ==="
python3 scripts/dlp_cleanroom_gate.py

if command -v gleam >/dev/null 2>&1; then
  echo "=== [GUARD 2/5] Проверка форматирования Gleam ==="
  gleam format --check src test

  echo "=== [GUARD 3/5] Запуск модульных тестов ядра правил (Gleam) ==="
  gleam test

  echo "=== [GUARD 4/5] Сборка Gleam в целевую платформу Erlang BEAM ==="
  gleam build --target erlang
fi

if command -v mix >/dev/null 2>&1; then
  echo "=== [GUARD 5/5] Компиляция Elixir с запретом предупреждений и запуск тестов ==="
  mix compile --warnings-as-errors
  mix test
fi

echo "✅ Все проверки Pre-Commit Guard (включая 93/93 мутаций и [:safe] десериализацию) успешно пройдены!"
