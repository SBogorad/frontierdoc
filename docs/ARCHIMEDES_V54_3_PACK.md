# Пакет помощи Архитектора «Архимед» для Zed (v54.3.0 / V54.1-04)

Этот архив содержит проверенные и готовые к применению модули, чтобы разгрузить Zed в спринте `v54.3.0` без изменения замороженного Слоя I (`src/frontier_rules/` и `formal/FrontierDocInvariants.lean` не затронуты).

## Состав пакета

| Файл | Что закрывает | Проверка в песочнице |
| :--- | :--- | :--- |
| `scripts/sign_zip_detached.py` | **V54.1-04:** detached-подпись Ed25519 поверх байтов ZIP, двойная подпись (`co-sign` `zed` + `droid`), ротация ключей через реестр | Проверен на реальном `v54.2.0.zip` |
| `scripts/test_zip_signature.py` | 6 позитивных и негативных тестов подписи ZIP (подмена 1 байта, обрезка, чужой ключ, нехватка подписантов) | `6/6 PASS` (`python3`) |
| `ui/src/offline_rules_bridge.mjs` | Расширение офлайн-паритета с **2 до 10 реальных правил** (Slop, OpenAPI, Positive Amount, RBAC-лимиты ролей/ИИ, Prompt Injection/XSS, DLP, Legal Hold, SoD 4-Eyes, пересечения отпусков, кворум совещаний) поверх уже скомпилированных модулей Gleam | Проверен синтаксис + логика |
| `scripts/offline_parity_test.mjs` | 22 автотеста офлайн-паритета на все 10 правил | `22/22 PASS` (`node`) |
| `patches/v54_3_honest_ui_and_cleanroom.patch` | **V54.3-03 + Clean-Room:** честная подпись «Локальная предпроверка: 10 правил из 32», уборка «нитки графика» и «турникета» в `ui/src/frontier_ui.gleam` и `priv/ui/manifest.webmanifest` | `git apply --check` чистый на `v54.2.0` |

## Порядок применения в рабочем дереве Zed (`../frontierdoc-sec` и `../frontierdoc-ui`)

1. Скопируйте скрипты и мост правил в соответствующие каталоги worktree:
   - В `../frontierdoc-sec`: `scripts/sign_zip_detached.py`, `scripts/test_zip_signature.py`.
   - В `../frontierdoc-ui`: `ui/src/offline_rules_bridge.mjs`, `scripts/offline_parity_test.mjs`.
2. Примените патч честного UI в `../frontierdoc-ui`:
   ```bash
   git apply patches/v54_3_honest_ui_and_cleanroom.patch
   ```
3. Пересоберите JS-бандлы (`priv/ui/app.js`, `priv/ui/offline_rules.js`) и прогоните тесты:
   ```bash
   node scripts/offline_parity_test.mjs
   python3 scripts/test_zip_signature.py
   ```
4. В `priv/ui/offline_shim.js` при вызове `window.__frontierOfflineRules.verify(input)` передайте дополнительные поля `role_id`, `home_unit`, `actor_kind`, а для `/api/vacations` и `/api/meetings` подключите `verifyVacation` / `verifyMeeting`.
