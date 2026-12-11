# Чек-лист переключения на единый Gleam + Lustre UI и вывода временных JS-модулей (Волна 2.1b)

Ветка: `dev/v0.1.0` (`VERSION=0.1.0`, `BUILD_APK=0`, `0` правок в `src/` и `lib/`).  
Основание: ADR-011, ADR-012 (§4, §6), согласованное разделение Волны 2.1 на 2.1a (`shared_contracts`) и 2.1b (паритет Lustre UI и вывод временных `priv/ui/cms_*.js`).

## 1. Условия безопасного переключения (Preconditions)
Переключение выполняется **строго после** закрытия видеоприёмки Этапа 1 (чтобы не ломать текущие приёмочные гейты `18/18 RED_OK` и `UI_PARITY_OK` до завершения бэкенд-приёмки Zed):
1. Пройдена видеоприёмка Этапа 1 (Playwright-сценарий `stage1_video_e2e.mjs` с субтитрами).
2. `packages/shared_contracts/` подключён в `packages/ui_lustre/gleam.toml` и проходит:
   - `gleam test` в `packages/shared_contracts/` (BEAM + JS);
   - `gleam test` в `packages/ui_lustre/` (**12/12 passed**, включая 5 встроенных DOM-тестов Lustre 5 `lustre/dev/query` на все 4 экрана, ADR-003+, ADR-010, 152-ФЗ и 63-ФЗ, 0 warnings в коде `ui_lustre`/`shared_contracts`);
   - `bash scripts/build_lustre_ui.sh` (`LUSTRE_BUILD_OK`, созданы `priv/ui/lustre/frontierdoc_ui.js` и `priv/ui/lustre/build_manifest.json`).
3. Обязательная **60-секундная видеоприёмка на `priv/ui/app_lustre.html`** (до удаления 4 временных `priv/ui/cms_*.js`) подтверждает 100% паритет 4 экранов:
   - Вход / Регистрация / Инвайт + строгая разводка Cookie+CSRF XOR Bearer;
   - Группы и ИИ-админ (список групп, ручные команды с `roles.can_delegate`, ИИ-план + Preview Diff с `preview_diff_token` и причиной);
   - Редактор S-01 (создание/правка, read-only `DocStatus`, 152-ФЗ UX-подсказка, `POST .../archive` и `POST .../restore`, 63-ФЗ запрет подписи ИИ);
   - Личный ИИ-ассистент (выбор `doc_ids`, 63-ФЗ отказ на подпись, 152-ФЗ, единые сообщения `errors.error_message_ru`).

## 2. Пошаговый план переключения (Zed / Hermes)
1. **Замена входной оболочки `/app`:**
   - Перевести `priv/ui/app.html` на содержимое `priv/ui/app_lustre.html` (единый `#fd-lustre-root` + загрузка `frontierdoc_ui.js` по `build_manifest.json`).
   - Удалить `priv/ui/app_lustre.html` после переноса.
2. **Вывод из эксплуатации временных JS-модулей Этапа 1:**
   - Удалить 4 временных файла:
     - `priv/ui/cms_auth_panel.js`
     - `priv/ui/cms_groups_admin_panel.js`
     - `priv/ui/s01_document_editor_panel.js`
     - `priv/ui/personal_ai_assistant_widget.js`
   - Удалить легаси-директорию `ui/` (React/TS/esbuild), если она ещё присутствует в ветке.
3. **Обновление аудит-гейтов:**
   - Обновить `ACTIVE_CORE_ALLOWLIST` в `scripts/audit_priv_ui_dead_files.mjs` (оставить `tokens.css`, `app.html`, `sw.js`, `lustre/*`, PWA-иконки).
   - Перевести Playwright E2E-сценарий на селекторы `[data-app="uklad-lustre"]`, `[data-screen="auth"|"groups"|"s01"]`, `[data-widget="personal-ai-assistant"]`.
4. **Проверка после переключения:**
   - `bash scripts/build_lustre_ui.sh` -> `LUSTRE_BUILD_OK`
   - `node scripts/audit_priv_ui_dead_files.mjs --strict` -> `PRIV_UI_AUDIT_OK`
   - Прогон Playwright E2E на живом стенде (`<= 90 сек`).

## 3. Откат (Rollback)
До удаления 4 временных `priv/ui/cms_*.js` обе оболочки (`app.html` и `app_lustre.html`) сосуществуют параллельно без конфликтов, поэтому на этапе 2.1a/2.1b переключение на `app_lustre.html` полностью обратимо в один клик.
