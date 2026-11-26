# Пакет агента «Лаплас» для вехи v56.0.0: Математический балансировщик нагрузки + Lean 4

Основание: ТЗ «Эгиды» №153 (веха `v56.0.0`, стыковка с контрактом `FrontierDoc.PotentialGuard`).
Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`: `32 / 109 / 33 / 93`) не затрагивается. Clean-Room, MIT.

## Состав пакета
1. `formal/WorkloadBalanceInvariants.lean` — 8 конструктивных теорем (`WB-01..WB-08`) на чистом Lean 4.9.0 без внешних импортов (`0 sorry / 0 axiom / 0 native_decide / 0 admit`):
   - `WB-01` (`safe_cap_respects_85pct_ceiling`) — соблюдение безопасного потолка 85% смены;
   - `WB-02` (`rebalance_never_exceeds_safe_cap`) — отсутствие перегрузки при прохождении шлюза;
   - `WB-03` (`transfer_conserves_total_workload`) — строгий закон сохранения суммарной нагрузки;
   - `WB-04` (`transfer_preserves_team_capacity`) — сохранение пропускной способности подразделения;
   - `WB-05` (`fairness_skew_bound_135pct`) — ограничение перекоса `<= 1.35x` медианы;
   - `WB-06` (`aging_priority_eliminates_starvation`) — отсутствие «вечных очередей» через priority aging;
   - `WB-07` (`rebalance_gap_strictly_decreases`) — строгое убывание разброса и конечность ребалансировки;
   - `WB-08` (`workload_balance_full_soundness`) — связный инвариант безопасности и живости.
2. `lib/frontier_doc/workload_balancer.ex` — исполняемый модуль Слоя II (`FrontierDoc.WorkloadBalancer`: `safe_cap_min/1`, `effective_priority/1`, `balance_queue/3`, `rebalance_team/3`), напрямую совместимый с `FrontierDoc.PotentialGuard`.
3. `test/workload_balancer_test.exs` — 6 ExUnit-тестов для `mix test`.
4. `scripts/verify_workload_balancer_math.py` — автономный верификатор (0 зависимостей, Fail-Closed).

## Подключение для Zed (в ветку `release/v56.0.0`)
```bash
# 1. Распаковать в корень репозитория (поверх пакета «Эгиды» potential_guard)
unzip -o frontierdoc_laplace_v56_0_workload_balancer.zip -d .

# 2. Добавить цель WorkloadBalanceInvariants в lakefile.lean и проверить на Lean 4.9.0
lake build WorkloadBalanceInvariants

# 3. Прогнать ExUnit и математический верификатор
mise exec -- mix test test/workload_balancer_test.exs
python3 scripts/verify_workload_balancer_math.py
```
В `scripts/docs_as_code_sync.py` учитывать отдельным companion-счётчиком: `WorkloadBalance: 8/8` (не смешивая с `core: 33/33`).
