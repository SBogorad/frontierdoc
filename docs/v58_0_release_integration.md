# v58.0.0 — интеграция пакета №174 и отчёта Orca №175

От `release/v57.2.0` (`34b6a6b`) без изменений замороженного Слоя I (32 / 109 / 33 / 93).

1. Пакет «Лапласа» `frontierdoc_laplace_v58_0_pre_meeting_analyzer.zip` (SHA-256 `fa036dad8cff17db1ad4b143353ef6c910f33cfe98a273692aa19aa1ece23754`): `lib/frontier_doc/pre_meeting_analyzer.ex`, 6 ExUnit-тестов, `formal/PreMeetingInvariants.lean` (7 теорем PM-01..PM-07, 0 `sorry`), автономный верификатор. Lean-таргет добавлен в `lakefile.lean`; счётчик PreMeeting: 7/7 отдельно от ядра 33/33.
2. `DocumentActor` проверяет хеш-цепочку инкрементально: подтверждённый префикс не пересчитывается на каждом `/api/state`; контрольная точка не сохраняется в снапшот и после рестарта цепочка проверяется целиком. Состояние повреждения липкое до `reset_state/1`. Формат ответа `{:ok | :corrupted, count}` не изменился.
3.Router переиспользует уже прочитанный журнал аудита для `turnstile_p99_ms`, убрав второй O(n) вызов `DocumentActor.list_audit_log()` на запрос.
4. Закрыты заметки «Эгиды» №173: `lakefile.lean` и каталог `loadtest/` вошли в `scripts/source_tree_hash.py`, поэтому попадают и в аттестацию, и в релизный ZIP; `docs_as_code_sync.py` проверяет компаньон PreMeeting 7/7.
5. Версия повышена до 58.0.0 (`versionCode` 58000), PWA-кэш и APK-ассеты синхронизированы.

Полный конвейер: `FRONTIERDOC_PARENT_SHA256=e2c3c6a795a34dfbb5d6e47e4cb60e932e9e552c1e1e81f0108d9fb1dd7d0fce`.
