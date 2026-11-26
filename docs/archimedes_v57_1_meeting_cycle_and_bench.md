# FrontierDoc v57.1 — Сквозной пилотный цикл совещания + нагрузочный стенд BEAM (10k–50k соединений)

**Автор:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT, 0 внешних зависимостей)  
**Основание:** Итоги пилотного опроса коллег (обезличенно зафиксированы в №168).  
**Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`):** **0 изменений**.

## Состав пакета (`frontierdoc_archimedes_v57_1_meeting_cycle_and_beam_bench.zip`)
1. `ui/src/meeting_cycle_core.mjs` — чистое ядро сквозного цикла `Обзор ранее выданных поручений → Протокол → Поручения (с проверкой потолка 85% через FrontierPotentialGuard) → Контроль исполнения`.
2. `priv/ui/meeting_cycle_panel.js` — автономная IIFE-панель (`window.FrontierMeetingCycle`, кнопка в левом верхнем углу — не пересекается с остальными модулями).
3. `scripts/test_meeting_cycle.mjs` — 8 автотестов Node.js против реального `priv/ui/potential_guard.js` (`MEETING_CYCLE_AND_BENCH_TEST_OK 8/8`).
4. `scripts/beam_concurrency_bench.exs` — воспроизводимый нагрузочный стенд Elixir/OTP на десятки тысяч одновременных легковесных процессов/подписчиков (`10 000` / `25 000` / `50 000`) с замером времени старта, расхода RAM на соединение (Б/соед.) и хвостовой задержки `p50/p95/p99` рассылки.

## Запуск и интеграция (Zed / Orca)
1. Распаковать в рабочую ветку и прогнать тесты UI-цикла:
   ```bash
   unzip -o frontierdoc_archimedes_v57_1_meeting_cycle_and_beam_bench.zip -d .
   node scripts/test_meeting_cycle.mjs
   ```
2. Подключить панель в `priv/ui/app.html` (и добавить в precache `sw.js`):
   ```html
   <script src="/app/static/meeting_cycle_panel.js"></script>
   ```
3. Прогнать нагрузочный бенчмарк на 10 000 и 50 000 соединений (на VPS или локально):
   ```bash
   elixir scripts/beam_concurrency_bench.exs --connections 10000 --rounds 5 --json-out bench_10k.json
   elixir scripts/beam_concurrency_bench.exs --connections 50000 --rounds 3 --json-out bench_50k.json
   ```
