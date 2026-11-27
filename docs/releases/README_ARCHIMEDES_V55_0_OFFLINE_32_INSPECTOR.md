# FrontierDoc v55.0.0 — Модуль «Архимеда»: Полный офлайн-движок (32/32) и «Инспектор решений»

**Автор модуля:** Главный Архитектор-Верификатор «Архимед»  
**Целевой релиз:** `v54.4.0` / `v55.0.0`  
**Замороженный Слой I (`src/frontier_rules/*.gleam`):** **0 изменений** (все 32 модуля вызываются напрямую из скомпилированного JS-слоя).

## Состав пакета (`frontierdoc_archimedes_v55_0_full_offline_32_inspector.zip`)
1. `ui/src/rule_catalog_ru.mjs` — русский инженерный каталог всех 32 модулей Слоя I (6 доменов, стандарты, коды нарушений, человекочитаемые пояснения и конкретные советы «Как исправить»; Clean-Room 100%).
2. `ui/src/offline_rules_bridge.mjs` — полный офлайн-движок (`ACTIVE_LOCAL_RULES_COUNT = 32`, `ENGINE_VERSION = "55.0.0"`), подключающий все 32 Gleam-модуля (`f01..f32`), полную обратную совместимость с `verify` / `verifyVacation` / `verifyMeeting`, новые методы `verifyModule(name, params)`, `verifyMatrix(bundle)`, `explain(codes)`, `catalog()` и поддержку полей `PC-01..PC-12` из `parity_corpus.json`.
3. `priv/ui/rule_inspector_panel.js` — самостоятельная визуальная UI-панель «Инспектор решений (32/32)» в классическом IIFE-формате без внешних зависимостей:
   - плавающая кнопка с живым индикатором статуса (зелёный/красный);
   - вкладка **«Последняя проверка»** (автоматически перехватывает событие `frontier:verdict` и показывает карточки нарушений с блоком «Как исправить»);
   - вкладка **«Живой тест»** (8 готовых сценариев: чистый документ, `[TBD]`, ATK-01, ATK-02, ATK-08 152-ФЗ, Legal Hold, SoD 4-глаз, ATK-10 Nonce + ручное редактирование полей);
   - вкладка **«Матрица 32/32»** (фильтр по 6 доменам и поиск по коду/названию).
4. `scripts/offline_full_32_test.mjs` — автономный набор из 68 автотестов на Node.js (32 PASS + 32 FAIL по каждому из 32 модулей, `verify_full_matrix`, сценарии `PC-06..PC-12`, синтаксис IIFE и Clean-Room гигиена).

## Интеграция для Zed (3 команды)
1. Распаковать пакет в корень рабочей ветки (`git worktree`):
   ```bash
   unzip -o frontierdoc_archimedes_v55_0_full_offline_32_inspector.zip -d .
   ```
2. Пересобрать IIFE-бандл офлайн-правил из реального Gleam JS-выхода и прогнать тесты:
   ```bash
   gleam build --target javascript
   bun build ui/src/offline_rules_bridge.mjs --outfile priv/ui/offline_rules.js --format=iife --minify
   python3 scripts/normalize_offline_rules_wording.py
   node scripts/offline_full_32_test.mjs
   ```
3. Подключить визуальную панель в `priv/ui/app.html` (одна строка сразу после `offline_shim.js`):
   ```html
   <script src="/app/static/rule_inspector_panel.js"></script>
   ```
   (по желанию ту же строку можно добавить и в `priv/ui/index.html`).
