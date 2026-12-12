# Handoff Архимеда: `v3_lustre_parity_r1` (поверх `ded1299`, цикл `harness_lock_v3`)

- **Агент:** Архимед (UI/UX, Gleam + Lustre 5, Calm UI / ADR-003+)
- **Ветка / версия:** `dev/v0.1.0`, `VERSION=0.1.0`, `BUILD_APK=0`
- **Базовый срез:** `ded1299dd40d1867e328621c38f835150c25fd1e` (ZIP SHA-256 `9cf82b35a4763c36166b17eec120e2406e163dd731fa85b7a5653f56938d9379`)
- **Основание:** Директива «Эгиды» `2026-12-11-dev-v0.1.0-aegis-directive-v3-lustre-parity-unified-auth-and-honest-video`, протокол сверки `2026-12-11-laplace-archimedes-wave2-3-crosscheck-and-v3-wiring`, контракт экранов Омы `ui_screens_v1.json` и аудиты №908–№910.
- **Пакет:** `frontierdoc_archimedes_dev_v0_1_0_v3_lustre_parity_r1.zip` (+ `.sha256`)

## Что сделано

1. **CSS-паритет всех 5 экранов Lustre 5 (убран голый HTML, Calm UI / ADR-003+):**
   - Все 5 вкладок (`auth`, `groups`, `s01`, `messages`, `s16`), верхняя шапка, навигация `role="tablist"` (`class="fd-tab"`, `role="tab"`, `aria-selected`), уведомления и виджет личного ИИ-помощника переведены на классы дизайн-системы `fd-*` (`fd-card`, `fd-card-head`, `fd-field`, `fd-input`, `fd-textarea`, `fd-btn`, `fd-btn-primary`, `fd-btn-quiet`, `fd-badge`, `fd-grid`, `fd-notice`, `fd-msg-list`, `fd-msg-item`).
   - В `priv/ui/app.html` и мобильное зеркало `deploy/mobile/public/app/index.html` добавлены минимальные вспомогательные классы (`.fd-btn-row`, `.fd-pill-group`, `.fd-list-clean`, `.fd-checkbox-row`, `.fd-intent-bar`, `.fd-s16-svg-wrap`, `.fd-assistant-dock`).

2. **Закрыты обе заглушки Омы №908 (0 запрещённых фраз-заглушек на 5/5 экранах):**
   - **`TabMessages` (`data-screen="messages"`):** живая форма отправки `<form>` (`Кому`, `Тема`, `<textarea>` текста, кнопка `Отправить`) и список входящих (`Обновить`), подключённые к `GET /api/messages/inbox` и `POST /api/messages/send` (`min_controls >= 4`).
   - **`TabS16` (`data-screen="s16"`):** вместо заглушки встроен интерактивный SVG-холст `s16_impact_canvas.gleam` (`>= 29` SVG-элементов внутри `<svg>` даже в 2-хоп режиме исполнителя, при норме Омы `min_graph_nodes >= 20`), живые вызовы `GET /api/s16/graph/state` и `POST /api/s16/analyze`, а также подключение к контракту Лапласа `live_crdt_commit.gleam` (`+0 WAL` в буфере, `+1 WAL` при явной фиксации, `resolve_s16_collision` с приоритетом ручной правки человека).

3. **Исправлена утечка Bearer-токена в HTML-атрибут `value` и доработано переключение auth-каналов:**
   - Ни пароль, ни Bearer-токен никогда не записываются в HTML-атрибут `value="..."` (`input.outerHTML` чист).
   - `init()` никогда не предзаполняет `bearer_input` из `localStorage`.
   - При переключении в Bearer/Cookie и выходе токен сохраняется/очищается в `localStorage` через `frontierdoc_ui_ffi.mjs`, сразу вызывается `GET /api/auth/me`.
   - В `TabS01` добавлена кнопка «Открыть документ» (`GET /api/s01/documents/:doc_id`) для честной проверки ACL `P1 200 / P2 404` прямо из UI в сценарии пересъёмки Гермеса.

4. **Встроены все 3 модуля Волны 2.3 по протоколу сверки с Лапласом:**
   - `intent_bar.gleam` (`view_compact`) — подключён к `log_to_preset.gleam` (`DeterministicPreset`, `pii_leaks == 0`, `data-debounce-ms="150"`), 0 расхода бюджета `data-primary-action="1"`.
   - `human_signoff_view.gleam` (`view_embedded`) — встроен в `TabS01` (риск-выжимка, TOCTOU `diff_sha256`, бейдж 63-ФЗ без «не спрашивать», выдача/отзыв токенов внешнего агента).
   - `s16_impact_canvas.gleam` — встроен в `TabS16` с подключением `live_crdt_commit.gleam`.
   - На каждой из 5 вкладок строго соблюдается лимит `<= 3` `data-primary-action="1"` даже при открытом ИИ-помощнике, `role="tablist"` ровно 1.

5. **Пересобран минифицированный бандл Lustre 5 и синхронизировано мобильное зеркало:**
   - `priv/ui/lustre/frontierdoc_ui.js` (`249 426` байт, SHA-256 `cac8c5880ca003333a54e5b3448960a0ebdae64bbe77b894dd79b88aebb1257d`) + `priv/ui/lustre/build_manifest.json`.
   - Идентичные копии синхронизированы в `deploy/mobile/public/app/index.html`, `deploy/mobile/public/app/static/lustre/frontierdoc_ui.js`, `deploy/mobile/public/app/static/lustre/build_manifest.json`.

## Проверки и гейты

- `gleam test --target javascript --runtime bun` (поверх `ded1299` + пакет Лапласа `7ecce88e…`): **32 passed, 0 failures**, 0 предупреждений в собственном коде.
- `python3 scripts/verify_adr010_historical_isolation.py --repo-mode`: **PASS** (`ADR010_ISOLATION_PASS`).
- `python3 scripts/verify_v66_3_2_ui_apk_wiring_gate.py`: **PASS** (`V66_3_2_UI_APK_WIRING_GATE_PASS`).
- `python3 scripts/verify_ui_wiring_execution.py`: **PASS** (`UI_WIRING_EXECUTION_OK`).
- Коллизии: **0 коллизий** с `laplace_w2_3_live_crdt_and_presets_r2` (`7ecce88e…`) и `cross_links_imperial_r1` (`0fa68c35…`); **0 байт** изменений в `src/`, `lib/`, `contracts/`, `packages/shared_contracts/`.
- Примечание для `harness_lock_v3.json`: пакет `v3_lustre_parity_r1` включает и заменяет автономный `w2_3_ui_modules_r2`; устаревший пакет `ec6ebc00…` остаётся исключённым.
