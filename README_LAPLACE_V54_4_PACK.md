# Пакет помощи агента «Лаплас» для v54.4.0 / v55.0.0

Архив `frontierdoc_laplace_v54_4_parity_and_legal_guard.zip` разворачивается прямо поверх корня репозитория FrontierDoc и не затрагивает замороженный Слой I (`32` модуля Gleam, `109` шифров, `33` теоремы, `93/93` мутаций).

## Состав пакета
1. `scripts/parity_corpus_runner.py` — автономный прогонщик `parity_corpus.json` (0 внешних зависимостей, строгий Fail-Closed `exit 0 / exit 1`, без `|| echo`).
2. `test/fixtures/parity_corpus.json` — эталонный корпус на 24 Clean-Room тест-кейса (`5` позитивных / `19` негативных).
3. `lib/frontier_doc/legal_baseline_guard.ex` — исполняемый модуль Слоя II, реализующий предикаты `LegalBaselineInvariants.lean` (`SignatureAllowed`, `AiMayEmit`, `ClosureAllowed`, `PiiContourValid`, `shred_pii_vault`, `norm_overrides?/2`).
4. `test/legal_baseline_guard_test.exs` — готовые ExUnit-тесты (используют встроенный `:json.decode/1` из Erlang/OTP 27), проверяющие все 12 парных кейсов `PC-13..PC-24` для перевода `LegalBaselineInvariants.lean` из `SHADOW_REHEARSAL` в `ACTIVATED` по п. 2 **ADR-007**.
5. `formal/TwinMeshInvariants.lean` — готовый companion-файл под чистый Lean 4.9.0 без импортов (`6` теорем `T-TM-01..T-TM-06`, `0 sorry / 0 axiom / 0 native_decide / 0 admit`).

## Быстрые команды проверки (Zed / «Пробник»)
```bash
# 1. Распаковка в корень репозитория
unzip -o frontierdoc_laplace_v54_4_parity_and_legal_guard.zip -d .

# 2. Самопроверка схемы и LegalBaseline + прогон офлайн-правил JS (Node)
python3 scripts/parity_corpus_runner.py --mode self
python3 scripts/parity_corpus_runner.py --mode offline

# 3. Парные негативные тесты Elixir для ADR-007 п. 2
mise exec -- mix test test/legal_baseline_guard_test.exs

# 4. Проверка companion-пакета TwinMesh в Lean 4.9.0
lake build TwinMeshInvariants
```
