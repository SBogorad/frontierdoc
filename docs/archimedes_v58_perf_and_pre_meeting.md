# FrontierDoc v58.0.0 — Пакет «Архимеда»: фикс бутылочного горлышка `DocumentActor` (ETS read-cache для k6) + UI/API `PreMeetingAnalyzer`

**Автор:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT)  
**Основание:** Отчёт Orca [№175](https://drive.google.com/file/d/1wGDiKC_7XQmJQAgrt-ILYM7X8b3msxXI/view?usp=drivesdk) (таймауты `DocumentActor` на `k6 average`) и модуль «Лапласа» [№174](https://docs.google.com/document/d/1hEaU0OC9n6Qv7fG9C0dXs1rOkWA_c7r-PWitGCFOiO0/edit) (`PreMeetingAnalyzer`).  
**Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`):** **0 изменений**.

## 1. Что исправляет патч производительности `DocumentActor` (из №175)
В отчёте Orca №175 профиль `k6 average` (~40 req/s) упёрся в 5-секундные таймауты одного последовательного `GenServer` (`DocumentActor`) по двум причинам:
1. Каждый `GET /api/state` вызывал `DocumentActor.verify_audit_chain()`, который вставал в общую очередь `GenServer` и заново пересчитывал SHA-256 всей истории `audit_log`.
2. Каждая мутация (`POST /api/dispatch`, `POST /api/acknowledge`) синхронно сериализовала и перезаписывала на диск весь `.etf`-снапшот (`persist_state_snapshot/1`), блокируя актор.

**Решение в `patches/v58_0_document_actor_ets_read_cache.patch`:**
- Введена lock-free таблица `:ets` (`:frontier_doc_meta`, `read_concurrency: true`), в которой в O(1) поддерживается актуальный `{:audit_chain_status, {:ok, seq}}`. `verify_audit_chain/0` для основного процесса читает из `:ets` за микросекунды без обращения к очереди `GenServer` (при этом сохранён `verify_audit_chain_full/1` для явной полной криптопроверки и совместимость с кастомными PID в тестах).
- Запись `.etf`-снапшота для рабочего именованного процесса переведена на дебаунс 250 мс (`:flush_snapshot` + немедленный сброс в `reset_state` и `terminate/2`), не затрагивая синхронную запись в PostgreSQL (`sync_ets` остаётся Fail-Closed!) и изолированные юнит-тесты с кастомным `:snapshot_path`.

## 2. Состав пакета (`frontierdoc_archimedes_v58_0_perf_and_pre_meeting_ui.zip`)
1. `patches/v58_0_document_actor_ets_read_cache.patch` — проверенный `git apply`-патч на `lib/frontier_doc/dispatch/document_actor.ex`.
2. `test/document_actor_read_cache_test.exs` — 2 ExUnit-теста (паритет `verify_audit_chain/0` с `verify_audit_chain_full/0` + всплеск 200 конкурентных чтений).
3. `lib/frontier_doc/web/pre_meeting_router.ex` — HTTP-роутер `POST /api/v1/pre_meeting/analyze` поверх `FrontierDoc.PreMeetingAnalyzer.analyze/3` («Лаплас» №174).
4. `ui/src/meeting_cycle_core.mjs` + `priv/ui/meeting_cycle_panel.js` — обновление до `v58.0.0` (офлайн-двойник `PM-01..PM-07`, бейдж «Нулевое совещание одобрено / Требуется разбор», хронические переносы `>=3`, 3-color DFS циклы DAG, критический путь и экономия минут).
5. `scripts/test_meeting_cycle.mjs` — 12 автотестов Node.js (`V58_PERF_AND_PRE_MEETING_TEST_OK 12/12`).

## 3. Интеграция для Zed (`release/v58.0.0`, 4 шага)
1. Распаковать пакет «Лапласа» (`frontierdoc_laplace_v58_0_pre_meeting_analyzer.zip`) и этот пакет в корень `release/v58.0.0`.
2. Применить патч `DocumentActor`:
   ```bash
   git apply patches/v58_0_document_actor_ets_read_cache.patch
   ```
3. В `lib/frontier_doc/web/router.ex` добавить одну строку рядом с `PotentialGuardRouter`:
   ```elixir
   forward "/api/v1/pre_meeting", to: FrontierDoc.Web.PreMeetingRouter
   ```
4. Прогнать `mix test test/document_actor_read_cache_test.exs test/pre_meeting_analyzer_test.exs` и `node scripts/test_meeting_cycle.mjs`.

После выката `release/v58.0.0` на VPS Orca может повторно прогнать `k6 average` (№169) и сравнить `p95` / `http_req_failed` до и после патча!
