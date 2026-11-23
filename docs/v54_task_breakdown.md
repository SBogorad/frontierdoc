# v54.0.0 — задачи по карточке №86 (board-core Rust/WASM)

Ветка: `release/v54.0.0` от `release/v53.3.0` (HEAD v53.3.2, коммит `28081b7`).
Слой I заморожен. Пакет: `frontierdoc_route_engine_v54_0_0.zip` с Диска.
Проверено: `cargo test --manifest-path wasm/board-core/Cargo.toml` — 32/32;
6 исторических примеров (`basic-fixed`, `parallel-queue`, `batch-workload`,
`priority-queue`, `fifo-vs-priority`, `sla-calendar`) названы по-русски и
используют ₽.

## V54-01 — Разместить локальные WASМ-ресурсы [DONE]

Скопировать `board_core.js`, `board_core_bg.wasm`, `board_core.d.ts` в
`priv/ui/board-core/`. Проверить: 0 внешних URL, SHA-256 wasm
`ab60ca4faf675303f9655dc6082a67d28bc5f6d7e010fa0052a33a1c11427850`.
Статус: выполнено в этой ветке.

## V54-02 — FFI-обёртка пяти функций [DONE]

`ui/src/board_core_ffi.mjs` и `ui/src/board_core.gleam` expose:
`validate_bpmn`, `run_bpmn`, `simulate_bpmn_seed_string`, `export_bpmn_xml`,
`import_bpmn_xml`. Загрузка только из `/app/static/board-core/`; результат
возвращается строкой `ok:...` / `error:...`. Gleam-тесты UI: 8/8.

## V54-03 — Кнопка в карточке маршрута [DONE]

В карточке маршрута добавить одну кнопку «Проверить и смоделировать маршрут»
внутри вкладки «Маршруты» (не в шапке). Должны отображаться понятные ошибки
структуры, прогноз срока (min, mean, P50/P90/P95), доля в срок, средняя
стоимость в ₽ и подсветка узкого места. Calm UI 4±1: новых кнопок в шапке 0.

## V54-04 — Импорт/экспорт BPMN 2.0 [DONE]

Подключить `<input type="file" accept=".bpmn">` и скачивание `.bpmn` через
`export_bpmn_xml` / `import_bpmn_xml`. Файл не должен уходить в сеть.

## V54-05 — Регрессия 6 исторических маршрутов [DONE]

Прогнать все 6 примеров через скомпилированный WASM в браузере и APК;
сверить, что ошибки пусты и стоимость указана в ₽. Добавить E2E-тест.

## V54-06 — Сетевая изоляция [DONE]

Playwright + CDP: в авиарежиме загрузить /app, открыть симуляцию маршрута,
проверить, что `request` не содержит внешних хостов (только localhost и
локальные `/app/static/board-core/*`). Отдельно — физическое устройство.

## V54-07 — Локализация [DONE]

0 англицизмов и знаков € на экране симуляции. Проверить DOM-сканнием.

## V54-08 — Аттестация и релиз [DONE]

Подписать `build_attestation.json` с родителем архива v53.3.2; обновить
`VERSION`, SW cache, APK versionName; собрать ZIP детерминированно через
`scripts/build_release_zip.py`, выложить `.sha256`.

## Публикация задач в GitVerse

Токен GitVerse сохранён с режимом 600 и работает через `https://api.gitverse.ru`.
Создан проект-доска `v54.0.0 — board-core` (id 20776) с четырьмя колонками.
Скрипт `scripts/gitverse_issues.py` создаёт задачи V54-01..V54-08 из этой разбивки
и закрывает V54-01/02. Прямой вызов `POST /issues` сейчас возвращает 403: нужно
право создания задач в токене либо включённый тип задач в веб-интерфейсе.
Пока права нет, тексты всех задач подготовлены в `reports/v54_issues_for_manual_paste.md`. 

## v54.1.0 — воспроизводимый Rust-исходник board-core

Ветка `release/v54.1.0` добавляет в репозиторий подлинный Rust-crate `wasm/board-core` (исходник MiroBoard v0.15.0, MIT), скрипт `scripts/build_board_core.sh` и документацию `docs/BOARD_CORE_RUST_SOURCE.md`. WASM/JS в `priv/ui/board-core` побайтово совпадают с v54.0.0; новая версия нужна только для того, чтобы движок можно было пересобрать из исходника. Слой I не меняется.
