# Архимед — Инвентаризация `priv/ui/` и матрица делегируемых QA-тестов (`dev/v0.1.0`, r1)

**Ветка:** `dev/v0.1.0` | **Ограничения:** `0` правок в `src/`, `BUILD_APK=0`, ADR-003 (Calm UI 4±1), ADR-010, Clean-Room MIT.

## 1. Аудит мёртвых файлов `priv/ui/` для Zed

На коммите `9a75181` в `priv/ui/` остаётся 44 файла (`ADR010_ISOLATION_PASS`), хотя активное ядро `/app` (после `r2.1`) использует ровно **6 файлов**:
- `priv/ui/tokens.css`
- `priv/ui/app.html`
- `priv/ui/app_core.js`
- `priv/ui/s01_document_card_preview.js`
- `priv/ui/s16_process_graph_panel.js`
- `priv/ui/sw.js`

*(Плюс опциональные PWA-ассеты: `manifest.webmanifest`, `icons/icon.svg`, `icons/icon-192.png`, `icons/icon-512.png`.)*

### Классификация легаси-файлов (по скану эталонного архива v66.5.1 + скрипт для живого репо)

Запуск точного аудита прямо в `dev/v0.1.0`:
```bash
node scripts/audit_priv_ui_dead_files.mjs --ui-dir=priv/ui
# Блокирующий гейт после чистки:
node scripts/audit_priv_ui_dead_files.mjs --ui-dir=priv/ui --strict
```

1. **Приоритет 1 — Удалить легаси-UI с запрещёнными маркерами (`DELETE_LEGACY_UI`):**
   - `first_run_onboarding.js`, `initiative_v63_panel.js`, `layer2_v65_workspace_panel.js`
   - `ai_firewall_tco_widget.js`, `app.css`, `doc_card_v65_1.css`, `doc_card_v65_1.js`
   - `error_probe.js`, `kya_indicator.js`, `merkle_journal_panel.js`, `workspace_ia_nav.js`
   - `app.js`, `index.html`, `offline_rules.js`, `offline_shim.js`, `offline_state.json`, `selftest.js`
2. **Приоритет 2 — Вынести в `priv/historical_1885/` (`MOVE_TO_HISTORICAL_1885`):**
   - `bpmn/*`, `fulltexts/*`, `map/*`
   - `correspondence_by_rank_v64_3.json`, `historical_bpmn_canvas_v66_5.js`, `imperial_showcase_dare_v64.json`, `imperial_showcase_texts_v64.json` (+ `.sha256`), `mps_graph_topology_v64.json`, `mps_living_history_v64.js`, `mps_monte_carlo_profiles_v62.json`, `mps_time_machine.js`, `mps_time_machine_player.js`, `tabel_cabinet_v64_3.js`
3. **Приоритет 3 — Проверить ссылки (`REVIEW_SHARED_WASM` / прочие):**
   - `board-core/*` (`board_core_bg.wasm` и обёртки) — оставить только при наличии активного маршрута.

---

## 2. Новые автотесты Архимеда (запускаются локально и в CI)

```bash
node scripts/test_dev_v0_1_0_ui_qa_hardening_r1.mjs
```

Проверяет без внешних зависимостей (Node.js built-ins):
1. **WCAG 2.1 AA контраст (`tokens.css`):** автоматический расчёт относительной яркости 20 пар «текст/фон» (`>= 4.5:1`, текущий минимум `4.90:1`), `0` `#000000`, `0` градиентов, `0` `box-shadow`, `0` внешних CDN.
2. **Сценарный жизненный цикл DOM (`app_core.js`):** прогон `401 -> ввод Bearer -> localStorage -> 200`, проверка `Authorization: Bearer` и `X-Idempotency-Key`, а также проверка `MutationObserver` на мгновенное скрытие (`.fd-service-marker-hidden`) динамически внедрённых служебных заглушек.
3. **Фаззинг конверта API и XSS-пытка (`app_core.js`, `s01_document_card_preview.js`, `s16_process_graph_panel.js`):** 15 битых/нестандартных JSON-конвертов, 4 XSS-вектора (`<script>`, `<img onerror>`, `<svg onload>`, `' onclick=`), граничные значения `clampZoom(40..300)`, все 3 стадии S-16, все коды отказов DLP/ACL/RBAC (`ONLY_EDITOR_CAN_DISCARD_BRANCH`, `DLP_RAW_PII_REJECTED`, `AGENT_PROCESSING_FORBIDDEN`, `DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND`, `INVALID_STAGE`) + живая сверка с `contracts/s01_s16_http_api_contract_v1.json`.
4. **10 RED-мутаций (`M01..M10`):** доказательство, что каждая новая проверка падает RED на реальном дефекте.

---

## 3. Тесты, делегируемые другим агентам

| Агент | Что проверить | Критерий приёмки (PASS) |
|---|---|---|
| **Hermes** (живой браузер / VPS) | 1) Вьюпорты `1280×720`, `1440×900`, `1920×1080`: `scrollWidth <= innerWidth` и стартовая высота `/app <= 780px`.<br>2) E2E-цепочка ошибок сети: `401 -> 200 -> 403 (discard) -> 422 (DLP)` без `console.error` и без видимых `0×0+` служебных маркеров.<br>3) Клавиатурная навигация (`Tab` / `Shift+Tab` / `Enter` / `Escape`) по вкладкам, форме токена и `#fd-human-gate`. | `0` JS-ошибок в консоли, `0` горизонтального скролла на всех 3 разрешениях, все переходы статусов отображаются в UI без поломки верстки. |
| **Zed** (CI / сборка / репо) | 1) Добавить `node scripts/test_dev_v0_1_0_ui_qa_hardening_r1.mjs` в контрольный прогон рядом с `test_dev_v0_1_0_s01_s16_http_api_r2.mjs`.<br>2) Прогнать `node scripts/audit_priv_ui_dead_files.mjs --ui-dir=priv/ui`, вычистить легаси-файлы и включить `--strict` в CI. | `10/10 RED_OK` + `PRIV_UI_AUDIT_OK` в `--strict` режиме. |
| **Laplace** (контракты / формальная часть) | Автосверка множества кодов ошибок и маршрутов в `contracts/s01_s16_http_api_contract_v1.json` с Elixir-обработчиками и `priv/ui/s01_document_card_preview.js` / `s16_process_graph_panel.js`. | `0` расхождений по `http_status`, `code`, `state_unchanged: true` и именам полей конверта `{ok, schema_version, data, error}`. |
| **Oma** (UX / когнитивная нагрузка) | Приёмка обновлённого `#fd-human-gate` и переключения вкладок «Сообщения / Карточка S-01 / Граф S-16» на соответствие ADR-003 (Calm UI 4±1, <= 3 primary actions, отсутствие жаргона). | Подтверждение `<= 3` первичных действий и понятности статусов до/после ввода Bearer-токена. |
