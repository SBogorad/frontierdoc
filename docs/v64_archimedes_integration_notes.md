# Пакет «Архимеда» v64.0.0 («Живая история МПС в графе») — Инструкция интеграции для Zed (поверх v63.1.1)

## 1. Состав пакета (5 файлов, 0 правок Слоя I, 0 правок `router.ex` и `VERSION`, 0 FAB)
- `priv/ui/mps_living_history_v64.js` — интерактивная векторная SVG-карта (0 внешних библиотек, зум 50–300% / pan / pinch / fullscreen на базе `window.FrontierRouteZoom` из `route_studio_zoom.js`) с переключением «Граф процессов G (128 / 374)» и «Граф ссылок между указами (483 + Устав 1885 г. №3055 + фильтры эпох 1881–1901 / 1902–1913)», встроенная читалка текстов («Современная орфография / Подлинник», URN, скан-первоисточник), карточка разбора D.A.R.E. и переход в «Маршруты и Монте-Карло» в 1 клик.
- `priv/ui/imperial_showcase_texts_v64.json` — офлайн-зеркало витрины Нестора №341 (366 287 Б ≤ 400 КБ, 27 указов, 0 PII, 0 актов > 1917 г.; готово к прямой замене на v2 от Нестора с №37636 и уточнёнными `monte_carlo_profile_id` без правки JS-кода).
- `priv/ui/mps_graph_topology_v64.json` — предвычисленная компактная топология графа `G` (128 вершин / 374 ребра / 172 циклических ребра) + узлы витринных указов для мгновенного офлайн-рендера в APK.
- `scripts/test_v64_living_history_pack.mjs` — автотест 6/6.
- `docs/v64_archimedes_integration_notes.md` — настоящая инструкция.

## 2. Подключение (2 места, без конфликтов)
1. В `priv/ui/app.html` (после `mps_time_machine_player.js` и `route_studio_zoom.js`) добавить:
   `<script src="/app/static/mps_living_history_v64.js" defer></script>`
2. В `priv/ui/sw.js` (массив `PRECACHE` для авиарежима APK) добавить:
   `"/app/static/mps_living_history_v64.js"`, `"/app/static/imperial_showcase_texts_v64.json"`, `"/app/static/mps_graph_topology_v64.json"`.
3. В `priv/ui/mps_living_history_v64.js` `MutationObserver` защищён от повторной записи (`if (box.querySelector("#fd-lh-slot")) return;`) по уроку Zed №332.
