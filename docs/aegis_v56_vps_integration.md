# Пакет «Эгиды» v56.0.0-r2: Контур потенциала + серверные API-ручки + набор тестов для VPS (Orca)

Автор: Куратор-Верификатор «Эгида» (Clean-Room, MIT).
Замороженный Слой I (`src/*.gleam`, `formal/FrontierDocInvariants.lean`) не затрагивается.

## ВАЖНО ДЛЯ ORCA (критическая проверка `.env` на VPS!)
В `lib/frontier_doc/web/router.ex` формат переменной окружения — **`FRONTIERDOC_API_TOKENS=<токен>:<роль>`** (сначала токен, затем двоеточие, затем роль — например, `FRONTIERDOC_API_TOKENS=<секретный_токен>:demo_team`), а НЕ `demo_team:<токен>`. Проверьте порядок в `/opt/frontierdoc/.env` перед запуском тестов, иначе сервер будет возвращать `401` даже с правильным заголовком `Authorization: Bearer <токен>`.

## Состав пакета
1. `lib/frontier_doc/potential_guard.ex` — серверный модуль Слоя II (белый список полей, потолок 85%, защита окна фокуса, отбор 3 главных задач, проверка перекоса команды).
2. `lib/frontier_doc/web/potential_guard_router.ex` — HTTP-подмаршрутизатор (`POST /api/v1/potential/{evaluate,recommend,fairness}`), подключается одной строкой в `FrontierDoc.Web.Router`:
   ```elixir
   forward "/api/v1/potential", to: FrontierDoc.Web.PotentialGuardRouter
   ```
3. `test/potential_guard_test.exs` — 9 ExUnit-тестов (6 модульных + 3 HTTP-теста через `Plug.Test`).
4. `priv/ui/potential_guard.js` + `scripts/test_potential_guard.mjs` — точный офлайн-двойник для APK/PWA (`POTENTIAL_GUARD_TEST_OK 7/7`).
5. `scripts/orca_vps_smoke_v56.py` — готовый скрипт живой проверки VPS без внешних зависимостей:
   - Прямо сейчас на `release/v55.2.1`:
     `python3 scripts/orca_vps_smoke_v56.py --base-url http://127.0.0.1:4000 --stage v55 --token "$TOKEN"`
   - После выката `v56.0.0`:
     `python3 scripts/orca_vps_smoke_v56.py --base-url http://127.0.0.1:4000 --stage v56 --token "$TOKEN"`
6. `scripts/check_privacy_whitelist.py` — автономный шлюз проверки белого списка полей профиля (`PRIVACY_WHITELIST_GATE_OK 2/2`).

## Чистая сборка на VPS (fix empty `/app`, уточнение Orca)

`priv/ui/app.js` намеренно не хранится в git (огромный сгенерированный бандл). Раньше Docker-образ проверял наличие готового файла, но не создавал его, поэтому `git clone && docker compose up -d --build` отдавал `/app` с 500 на `/app/static/app.js`. Теперь `Dockerfile` собирает Lustre UI из `ui/` directly: фиксированный Bun 1.4.2 (musl, SHA-512 + SHA-256), `gleam build --target javascript` и `bun build ... --outfile=../../../../priv/ui/app.js`. Проверено на чистом `git archive HEAD` без `priv/ui/app.js`: `docker build --no-cache` зелёный, живой контейнер отдаёт `/app` (`text/html`), `/app/static/app.js` (`text/javascript`, 200, sha256 `8ebf777a…`) и 404 для отсутствующего ассета.
