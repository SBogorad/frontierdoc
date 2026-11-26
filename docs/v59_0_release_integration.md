# v59.0.0 — интеграция пакетов №181, №182, №185, №187

От `release/v58.0.0` (e006097) в существующем worktree. Слой I заморожен (32 / 109 / 33 / 93).

1. Пакет №181: `formal/DeadlineRiskInvariants.lean` (7/7, исправлена строка 77).
2. Пакет №182 «Эгиды»: `config/workspace_ia.json` (STATIC_ONLY, 4 корня, 7 дочерних, 11 узлов), `test/fixtures/mps_time_machine_1885_1913.json`, `priv/ui/mps_time_machine.js`, тест 5/5.
3. Пакет №185 «Лапласа»: `formal/IaAndTabelInvariants.lean` (10/10), `lib/frontier_doc/ia_and_tabel_guard.ex`, ExUnit-тесты, `scripts/verify_ia_and_tabel.py`.
4. Пакет №192 «Архимеда» v59.1.0 (заменяет №186 и №187): три патча — пул БД / `api/state`, `route_studio.js` и P0-харднинг (path traversal, security headers/CORS, fail-closed permit, HMAC-ключ подписи), `priv/ui/workspace_ia_nav.js`, `priv/ui/mps_time_machine_player.js`, тест 10/10. В `sync_meta_ets/2` убран неиспользуемый default-аргумент (иначе `mix compile --warnings-as-errors`).

P0-харднинг по №189/№192: `safe_ui_static_path/1` (запрет `..`, null-байтов и исходников, 403), security headers и `FRONTIERDOC_CORS_ORIGIN`, fail-closed permit, HMAC-вывод ключа подписи, `db_connection` 2.10.3 (`mix hex.audit` без advisories). Добавлен тест `GET /app/static/../../mix.exs`.

Lean-таргеты: 8 целей, 94 теоремы (33 + 16 + 6 + 8 + 7 + 7 + 7 + 10), 0 `sorry`.
Конвейер: 91 Gleam, 144 Elixir, 93/93 мутаций, 47 контрактов / 1000 fuzz; V59-тесты 5/5 и 8/8 включены в `scripts/deepseek_flash_build_verify.sh`.
Родитель аттестации — архив v58.0.0 `80cac207171b672897f9416251a0eb4abd5f8740bfb013d7ed2be6feddbea793`.


## v59.0.1 (патч зума)
Добавлен `priv/ui/route_studio_zoom.js` (векторный viewBox 50–300%, колесо, pan, pinch, fullscreen), тест `ROUTE_STUDIO_ZOOM_TEST_OK 4/4`, скрипт подключён в `priv/ui/app.html` и precache `priv/ui/sw.js`. Флаки-тест `IdempotencyPlugTest` переведён на `start_supervised!` (владение счётчиком у супервизора ExUnit).


## v59.0.2 (чистое первое впечатление)
Убраны латынь, устаревшие версии и технический жаргон из видимых заголовков, вкладок и стартовых экранов (`priv/ui/index.html`, `priv/ui/app.html`, мобильные копии). Добавлена автономная закрываемая карточка онбординга `priv/ui/onboarding_card.js` (30 секунд: документооборот, маршруты и Монте-Карло, человеческая подпись, исторические документы МПС 1885–1913). Автотест `ONBOARDING_CARD_TEST_OK 5/5` включён в конвейер.
