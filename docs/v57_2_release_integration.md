# v57.2.0 — интеграция пакетов №168 и №169

От `release/v57.0.0` (1eb6bc8) без изменений Слоя I (32 / 109 / 33 / 93).

1. `ui/src/meeting_cycle_core.mjs` + `priv/ui/meeting_cycle_panel.js`: Четырёхшаговый meeting cycle with 85% load guard from `priv/ui/potential_guard.js`, offline IIFE panel.
2. `scripts/beam_concurrency_bench.exs`: локальный/серверный стенд OTP на 10k/25k/50k подписчиков с p50/p95/p99 и RAM/соединение.
3. `loadtest/k6/*`: Grafana k6 сценарии обычной работы, профили smoke/average/stress/spike, `VPS_TUNING_CHECKLIST.md`.
4. Тесты: `node scripts/test_meeting_cycle.mjs` и `node scripts/test_k6_load_kit.mjs` включены в общий конвейер.

UI-скрипт добавлен в `priv/ui/app.html` и в precache `priv/ui/sw.js`; APK-ассеты обновлены через `scripts/sync_zero_server_assets.py` и `npx cap sync android`.
