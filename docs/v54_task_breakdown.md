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

## V54-03 — Кнопка в карточке маршрута [TODO]

В карточке маршрута добавить одну кнопку «Проверить и смоделировать маршрут»
внутри вкладки «Маршруты» (не в шапке). Должны отображаться понятные ошибки
структуры, прогноз срока (min, mean, P50/P90/P95), доля в срок, средняя
стоимость в ₽ и подсветка узкого места. Calm UI 4±1: новых кнопок в шапке 0.

## V54-04 — Импорт/экспорт BPMN 2.0 [TODO]

Подключить `<input type="file" accept=".bpmn">` и скачивание `.bpmn` через
`export_bpmn_xml` / `import_bpmn_xml`. Файл не должен уходить в сеть.

## V54-05 — Регрессия 6 исторических маршрутов [TODO]

Прогнать все 6 примеров через скомпилированный WASM в браузере и APК;
сверить, что ошибки пусты и стоимость указана в ₽. Добавить E2E-тест.

## V54-06 — Сетевая изоляция [TODO]

Playwright + CDP: в авиарежиме загрузить /app, открыть симуляцию маршрута,
проверить, что `request` не содержит внешних хостов (только localhost и
локальные `/app/static/board-core/*`). Отдельно — физическое устройство.

## V54-07 — Локализация [TODO]

0 англицизмов и знаков € на экране симуляции. Проверить DOM-сканнием.

## V54-08 — Аттестация и релиз [TODO]

Подписать `build_attestation.json` с родителем архива v53.3.2; обновить
`VERSION`, SW cache, APK versionName; собрать ZIP детерминированно через
`scripts/build_release_zip.py`, выложить `.sha256`.

## Публикация задач в GitVerse

Прямой доступ к issues API из окружения отсутствует: GET
`https://gitverse.ru/Bogorad/frontierdoc/issues` вернул HTTP 429, токена
GitVerse в окружении нет. Поэтому задачи подготовлены в этом файле и готовы
к переносу в issue трекер вручную (заголовки V54-01..V54-08 выше). 
