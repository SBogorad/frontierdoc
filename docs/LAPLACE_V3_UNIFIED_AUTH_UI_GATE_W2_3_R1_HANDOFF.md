# Лаплас — Пакет `harness_lock_v3` (единая auth-шина Stage1+S-01 + UI-гейт Омы + Волна 2.3 r2)

- **Ветка / версия:** `dev/v0.1.0` (`VERSION=0.1.0`, `BUILD_APK=0`, без релизных тегов)
- **Базовый коммит:** `ded1299dd40d1867e328621c38f835150c25fd1e` (архив SHA-256 `9cf82b35a4763c36166b17eec120e2406e163dd731fa85b7a5653f56938d9379`)
- **Директива:** `2026-12-11-dev-v0.1.0-aegis-directive-v3-lustre-parity-unified-auth-and-honest-video` (Раздел 3 — задачи Лапласа)
- **Изоляция:** `0` байт в `src/` (ADR-001), `0` байт в `priv/ui/` и `packages/ui_lustre/` (контур Архимеда), `0` правок в `contracts/gates_registry_v1.json` (сохранён лимит 78 гейтов).

## 1. Единая auth-шина Stage1 + S-01 / S-16 / Messages (`lib/`, `test/`)

- **`lib/frontier_doc/web/router.ex`**:
  - Добавлен контур `unified_stage1_path?/1` для `/api/s01/*`, `/api/s16/*`, `/api/messages/*`.
  - Сохранена 100% обратная совместимость с legacy `FRONTIERDOC_API_TOKENS` и демо-режимом (`allow_anonymous_api`).
  - Принимает Stage1 Cookie+CSRF (после `/api/auth/login`) и Stage1 Bearer (`Stage1.Store.bearer/1`) с проверкой `membership_epoch` и TTL, в том числе при пустом `FRONTIERDOC_API_TOKENS`.
  - Жёсткий ADR-012 XOR: одновременная передача `Authorization: Bearer` и `X-CSRF-Token` даёт `401 AUTH_CHANNEL_AMBIGUOUS`.
  - В `access-control-allow-headers` добавлен `x-csrf-token`.
- **`lib/frontier_doc/web/acl_plug.ex`**:
  - В `@role_levels` добавлены Stage1-роли `"group_admin" => 30`, `"editor" => 30`, `"member" => 20`, `"student" => 20` (проходят `mutation_floor = 20`, но остаются строго ниже `@admin_level = 40`, не получая доступа к `/api/admin/*`, `/api/demo/reset`, `/api/security/t37/reset`). Роль `"viewer" => 10` по-прежнему блокируется на мутациях (fail-closed).
- **`lib/frontier_doc/web/handlers/s01_s16_api.ex`**:
  - При создании документа (`POST /api/s01/documents`) записываются `owner_user_id` (из серверного `stage1_principal.user_id`) и проверенный `group_id` (чужая группа → `403 GROUP_ACCESS_DENIED`).
  - На чтении (`GET /api/s01/documents`, `GET /api/s01/documents/:doc_id`) и всех мутациях S-01 (плюс `s01_content_access?/2` в S-16) для Stage1-пользователей действует честный ACL: создатель (`P1`) и участники его группы получают `200`, второй авторизованный пользователь (`P2`) получает `404 DOCUMENT_NOT_FOUND` (anti-enumeration ACL-05) и не видит документ в списке. Legacy-документы без `owner_user_id` продолжают проверяться по мандату без изменений.
- **`test/frontier_doc/stage1/unified_auth_s01_acl_test.exs`**:
  - 5 ExUnit-тестов: login Cookie+CSRF → `POST/GET /api/s01/documents` (`P1 201/200`, `P2 404`), Stage1 Bearer + `401 AUTH_CHANNEL_AMBIGUOUS`, работа без `FRONTIERDOC_API_TOKENS`, совместимость с legacy Bearer, `group_admin` vs `/api/demo/reset` и `DELETE → 405 PHYSICAL_DELETE_FORBIDDEN`.

## 2. Гейт деградации UI Омы в `scripts/verify_ui_wiring_execution.py` + `contracts/ui_screens_v1.json`

Встроен в существующий скрипт без расширения реестра гейтов (78 гейтов в `ded1299`), со всеми 4 правками R-2:
1. **R-2a:** мутация M3 в `--self-test` выполняется на здоровом экране `auth` (`controls: 16 → 10`, падение `-37.5% > 30%`) и явно проверяет маркер `CONTROLS_DROP`.
2. **R-2b:** в `contracts/ui_screens_v1.json` на экране `s16` используется `must_render_any: ["svg", "canvas"]` (OR), чтобы чистый Lustre SVG граф не давал ложного RED.
3. **R-2c:** проверка `must_call_api` подключена в `check_ui_screen()` и покрыта негативной мутацией M6 (`MUST_CALL_API`).
4. **R-2d:** аргумент `--contract` передаётся и в `--snapshot-json`, и в `--self-test`; зафиксировано примечание о потолке 78 гейтов.

## 3. Включённый пакет Волны 2.3 `r2` (`7ecce88e…`)

Все 7 проверенных файлов (у Гермеса `shared_contracts 53/53 BEAM+JS`):
- `packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam`
- `packages/shared_contracts/src/frontierdoc_shared_contracts/log_to_preset.gleam`
- `packages/shared_contracts/test/live_crdt_commit_test.gleam`
- `packages/shared_contracts/test/log_to_preset_test.gleam`
- `contracts/wave2_3_live_and_presets_contract_v1.json`
- `formal/Wave23LiveCrdtAndPresetInvariants.lean` (`8` теорем, `violations=0`)
- `scripts/verify_w2_3_live_crdt_and_presets.py`

## 4. Команды живой проверки для Гермеса / Zed

```bash
mix test test/frontier_doc/stage1/unified_auth_s01_acl_test.exs \
         test/frontier_doc/stage1/auth_test.exs \
         test/frontier_doc/stage1/s01_archive_test.exs \
         test/frontier_doc/security/s01_acl_durable_test.exs \
         test/frontier_doc/web/security_audit_20261210_regression_test.exs
(cd packages/shared_contracts && gleam test && gleam test --target javascript)
python3 scripts/verify_ui_wiring_execution.py
python3 scripts/verify_ui_wiring_execution.py --self-test --contract contracts/ui_screens_v1.json
python3 scripts/verify_w2_3_live_crdt_and_presets.py --require-lean
python3 scripts/audit_lean_nontriviality_v66.py --strict-verifies formal/Wave23LiveCrdtAndPresetInvariants.lean
```
