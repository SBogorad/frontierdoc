# FrontierDoc v57.2 — Нагрузочный пакет Grafana k6: «Обычная работа» (указания, ответы и «Мой день»)

**Автор:** Главный Архитектор-Верификатор «Архимед» (Clean-Room, MIT)  
**Проверено против реальных маршрутов `v56.0.0` (`lib/frontier_doc/web/router.ex`).**

## Что тестируют сценарии («обычная работа» сотрудников)
1. **Чтение ленты и совещаний (60% трафика):** `GET /api/state`, `GET /api/meetings`, `GET /api/events/stats`.
2. **Передача указания → ответ / квитанция (25% трафика):** отправка указания через `POST /api/dispatch` (с уникальным `X-Idempotency-Key`) и сразу ответ получателя через `POST /api/acknowledge` (85% `acknowledged` «Принято к исполнению», 15% `disputed` «Запрос уточнения»).
3. **Экран «Мой день без рутины» (15% трафика):** `POST /api/v1/potential/recommend` + `POST /api/v1/potential/evaluate`.

## 4 профиля нагрузки (открытый цикл `constant-arrival-rate` против Coordinated Omission)
- `smoke` — 3 пользователя, 30 сек (быстрая проверка токена и маршрутов).
- `average` — штатный рабочий день (30 req/s: 18 чтений + 8 циклов «указание→ответ» + 4 «Мой день», 3 минуты).
- `stress` — ступенчатый разгон до 260 req/s для поиска точки насыщения VPS.
- `spike` — резкий «утренний вход» до 150 req/s.

## Быстрый запуск (с отдельной клиентской машины)
```bash
unzip -o frontierdoc_archimedes_v57_2_k6_load_test_kit.zip -d .
node scripts/test_k6_load_kit.mjs

# 1. Быстрая проверка:
BASE_URL="https://62-113-108-70.sslip.io" API_TOKEN="$TOKEN" bash loadtest/k6/run_vps_profiles.sh smoke

# 2. Штатный рабочий день (с защитой от Coordinated Omission):
BASE_URL="https://62-113-108-70.sslip.io" API_TOKEN="$TOKEN" bash loadtest/k6/run_vps_profiles.sh average
```
Перед `stress`/`spike` сверьте лимиты `ulimit -n` и PostgreSQL по `loadtest/k6/VPS_TUNING_CHECKLIST.md`.
