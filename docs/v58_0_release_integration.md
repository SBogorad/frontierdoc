# v58.0.0 — интеграция пакетов №174, №176, №177 и отчёта №175

От `release/v57.2.0` (`34b6a6b`) без изменений замороженного Слоя I (32 / 109 / 33 / 93). Все артефакты публикуются под одной версией v58.0.0; родитель аттестации — ZIP v57.2.0 `e2c3c6a795a34dfbb5d6e47e4cb60e932e9e552c1e1e81f0108d9fb1dd7d0fce`.

## Состав

1. «Лаплас» №174: `lib/frontier_doc/pre_meeting_analyzer.ex` (вердикт «Нулевое совещание», просрочки, хронические переносы, DAG-циклы, критический путь, перегрузка >85%), 6 ExUnit-тестов и `formal/PreMeetingInvariants.lean` (7 теорем PM-01..PM-07, Lean-таргет, 0 `sorry`).
2. «Архимед» №177: проверенный патч `DocumentActor` — lock-free ETS `:frontier_doc_meta` с O(1) статусом цепи (`verify_audit_chain/0`, полная проверка доступна как `verify_audit_chain_full/1`), дебаунс `.etf`-снапшота 250 мс только для рабочего именованного процесса; 2 ExUnit-теста; `FrontierDoc.Web.PreMeetingRouter` с `POST /api/v1/pre_meeting/analyze` (Bearer/IdempotencyPlug от основного роутера); обновлённая офлайн-панель цикла совещания с бейджем «Нулевое совещание» и 12 Node-тестов.
3. «Лаплас» №176: `lib/frontier_doc/deadline_risk_forecaster.ex` (детерминированный xorshift64* прогноз риска срывов сроков, каскадные задержки и 안전ное перераспределение под потолком 85%) и 5 ExUnit-тестов. Companion `formal/DeadlineRiskInvariants.lean` принят в дерево, но Lean-таргет не включён: на Lean 4.9.0 theorem `reassignment_respects_85_cap` (строка 77) падает с `unfold failed to unfold 'FrontierDoc.DeadlineRiskInvariants.canReassign' at target targetLoad + taskLoad ≤ maxSafeLoadBp`. Доказательство агента не изменялось; ждём исправленную версию. Lean-счётчик релиза — 77 теорем (6 целей).
4. Закрыты заметки «Эгиды» №173 по упаковке: `lakefile.lean`, `lean-toolchain` и `loadtest/` вошли в `scripts/source_tree_hash.py`, поэтому попадают и в аттестацию, и в ZIP. `docs_as_code_sync.py` проверяет компаньон PreMeeting 7/7 отдельно от ядра 33/33. В распакованном ZIP проходят `docs_as_code_sync.py`, `test_k6_load_kit.mjs` и `lake build PreMeetingInvariants`.
5. Версия 58.0.0 (`versionCode` 58000), PWA-кэш и APK-ассеты синхронизированы (`sync_zero_server_assets.py`, `cap sync android`).

## Контур проверки

`FRONTIERDOC_PARENT_SHA256=e2c3c6a795a34dfbb5d6e47e4cb60e932e9e552c1e1e81f0108d9fb1dd7d0fce sh scripts/deepseek_flash_build_verify.sh` — `BUILD_AND_VERIFICATION_GREEN`. Живой k6 `average` после выката на VPS остаётся за Orca (№178): локальные тесты подтверждают паритет чтения цепи и снижение блокировок, но измеренное улучшение p95 будет заявлено только после повторного прогона на сервере.
