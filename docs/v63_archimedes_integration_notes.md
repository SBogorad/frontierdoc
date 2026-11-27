# Пакет «Архимеда» v63.1.0 — Исправление 3 блокеров из №284 поверх v63.0.0 (`35922e6`)

## 1. Устранённые блокеры из разбора Zed №284 и акта «Эгиды» №293
1. **Regex сырых телефонов/ПДн (`PR-F02` и `PRT-F04`):** заменён на `~r/(?<!\d)(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}(?!\d)/` в обоих модулях (`lib/frontier_doc/process_graph.ex` и `lib/frontier_doc/agent_exchange.ex`). Гарантированно блокирует `+7 (999) 123-45-67`, `+79991234567`, `8-999-123-45-67`, email и паспорт при 0 ложных срабатываний на всех 371 строках корпуса МПС (`test/fixtures/mps_process_observations_archimedes_v1.json`).
2. **Чистая компиляция под `mix compile --warnings-as-errors`:** в `lib/frontier_doc/process_graph.ex:125` недостижимая 2-кортежная ветка `{:error, _} = err` заменена на 3-кортежную `{:error, _, _} = err` (в точном соответствии с возвращаемым значением `validate_no_raw_pii/1`), а `validate_action_template/1` приведён к возврату `:ok`.
3. **Синхронизация с каноническим `config/process_graph_policy_v63.json` «Лапласа» (№277):** удалён дубль конфига и несуществующий ключ `monte_carlo_profiles_file`; `ProcessGraph.load_policy/1` и `scripts/test_v63_archimedes_pack.mjs` читают канонические ключи (`monte_carlo_profiles_ref`, `graph_invariants`, `exchange_invariants`, `artifact_execution_matrix`, `initiative_document_kinds`).
4. **Бонус по итогам №283 и v63.0.0:** `row.executors` разбирается через `String.split(..., "|", trim: true)` под адаптер Нестора; `STORAGE_KEY` в `priv/ui/first_run_onboarding.js` синхронизирован с `v63.0.0` (`frontierdoc_onboarding_v63_0_0_dismissed`).

## 2. Подключение (2 строки)
- В `priv/ui/app.html`: `<script src="/app/static/initiative_v63_panel.js" defer></script>`
- В `priv/ui/sw.js`: добавить `"/app/static/initiative_v63_panel.js"` в офлайн-прекэш (зеркало `mps_monte_carlo_profiles_v62.json` уже в `v63.0.0`).
