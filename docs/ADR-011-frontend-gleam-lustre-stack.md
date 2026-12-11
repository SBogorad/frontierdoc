# ADR-011: Единый фронтенд-стек УКЛАД (FrontierDoc) на Gleam + Lustre

- **Статус:** Согласован к первой живой сборке в CI (выровнен с ADR-012 Лапласа)
- **Ветка / база:** `dev/v0.1.0` @ `26bea77e0e49b0164ed267da4e791e04c54614d5` (`VERSION=0.1.0`, `BUILD_APK=0`)
- **Слой I (`src/`):** Неизменен (ADR-001, diff = 0 байт)
- **Лицензия:** Clean-Room MIT

## 1. Контекст и цель
В проекте уже используется Gleam как основной язык ядра. Рост ручных vanilla-JS модулей в `priv/ui/*.js` с рендерингом через `innerHTML` и ручным `escapeHtml` создаёт риск XSS-регрессий и рассинхрона типов при переходе к Live-режиму и интерактивному графу процессов S-16.

Цель ADR-011 — закрепить **один типобезопасный стек Gleam + Lustre 5** для всего пользовательского интерфейса `/app` и поэтапно вывести из эксплуатации ручные vanilla-JS файлы без блокировки стыковки Этапа 1.

## 2. Архитектурное решение
1. **Расположение пакета (вне замороженного `src/`, согласовано с ADR-012):**
   - Исходный код интерфейса размещается в самостоятельном Gleam-пакете `packages/ui_lustre/` (`target = "javascript"`).
   - Зависимости зафиксированы на ветке Lustre 5: `lustre >= 5.0.0 < 6.0.0`, `rsvp >= 2.0.0 < 3.0.0`, `gleam_http >= 4.0.0 < 5.0.0`, `gleam_json >= 3.0.0 < 4.0.0`, `gleam_stdlib >= 1.0.0 < 2.0.0`, а в `[dev-dependencies]` — `lustre_dev_tools >= 2.0.0 < 3.0.0` и `gleeunit >= 1.0.0 < 2.0.0`.
   - Архитектура приложения: `lustre.application(init, update, view)` с побочными эффектами `Effect(Msg)` через `rsvp.send` и минимальным 24-строчным JS-FFI (`frontierdoc_ui_ffi.mjs`) только для `document.cookie`, `localStorage`, `window.location.origin` и регистрации Service Worker.
2. **Безопасность по конструкции (Security by Construction):**
   - **0 `innerHTML`:** виртуальный DOM Lustre автоматически экранирует текстовые узлы.
   - **Разделение каналов на уровне типов и HTTP-клиента:** `pub type AuthChannel { Guest CookieCsrf(csrf_token: String) BearerAgent(token: String) }` + `api.apply_auth_channel` делают невозможной одновременную отправку Cookie+CSRF и Bearer (покрыто `gleeunit`).
   - **Запрещённые команды непредставимы:** `pub type CmsCommand` содержит ровно 5 канонических глаголов (`CreateGroup`, `AddMember`, `RemoveMember`, `SetRole`, `ArchiveGroup`); `delete_group`, `ai_sign_document`, `force_document_status` не существуют в типе.
   - **Единая таблица RBAC:** `role_rank` строго совпадает с `contracts/cms_group_command_api_v1.json` (`viewer: 1, student: 2, member: 2, editor: 3, group_admin: 4, owner: 5`).
   - **152-ФЗ:** обязательная токенизация и DLP выполняются на сервере Слоя II до обращения к LLM; UI показывает только UX-предупреждение.
3. **Воспроизводимая сборка и `sw.js`:**
   - Скрипт `scripts/build_lustre_ui.sh` выполняет `gleam deps download`, `gleam build --target javascript --warnings-as-errors`, `gleam test --target javascript`, собирает самодостаточный бандл `priv/ui/lustre/frontierdoc_ui.js` (~92 КБ, `tools.lustre.bin.bun = "system"`) командой `gleam run -m lustre/dev build --minify --outdir=../../priv/ui/lustre --no-html=true` и генерирует `priv/ui/lustre/build_manifest.json` (`versioned_path: /app/static/lustre/frontierdoc_ui.js?v=<sha256_12>`).
   - Service Worker (`priv/ui/sw.js`) использует строгий `network-only` для `/api/*`, `/live/*`, `/app` и `/app/static/lustre/build_manifest.json` и `network-first` для `/app/static/lustre/frontierdoc_ui.js`.
4. **План поэтапного перехода (без остановки Этапа 1):**
   - **Шаг 1 (сейчас):** Этап 1 стыкуется с бэкендом Zed на `stage1_r1_3_lustre_app` (все модули `r1.2` + готовый к компиляции пакет `packages/ui_lustre` на `lustre.application` + `rsvp`). Параллельно Zed/Гермес включают `scripts/build_lustre_ui.sh` в CI и удаляют старый `priv/ui/app.js` из `26bea77e`.
   - **Шаг 2:** Новые сложные экраны — интерактивный граф процессов **S-16** и **Live-режим** (по ADR-012) — сразу реализуются в `packages/ui_lustre/` без написания нового vanilla JS.
   - **Шаг 3:** После первой зелёной E2E-приёмки Lustre-бандла в `/app` экраны Этапа 1 (`cms_auth`, `cms_groups_admin`, `s01_editor`, `personal_ai_widget`) переключаются на `packages/ui_lustre/`, а старые `.js`-файлы удаляются из `priv/ui/` и `ACTIVE_CORE_ALLOWLIST`.
