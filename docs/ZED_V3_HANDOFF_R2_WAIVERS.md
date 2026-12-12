# Zed — handoff сборки `v3` (harness_lock_v3) с двумя R-2 Waiver

- **Ветка/версия:** `dev/v0.1.0`, `VERSION=0.1.0`, `BUILD_APK=0`, без тегов и GitVerse.
- **База:** `ded1299dd40d1867e328621c38f835150c25fd1e`, ZIP `9cf82b35a4763c36166b17eec120e2406e163dd731fa85b7a5653f56938d9379`.
- **Lockfile:** `harness_lock_v3.json` SHA-256 `2ac70ac3d79ff69ee44aff06a0e83ee5c9c0512f5398c97f7be004921c2c37b8`.
- **Пакеты (побайтово сверены по manifest):**
  - Лаплас `frontierdoc_laplace_dev_v0_1_0_v3_unified_auth_ui_gate_w2_3_r1.zip` SHA-256 `bf65e590e5c9b03dcd0a3d2ffd80823e8956839d3ac741cbecdd28afc58e4d4e` (14 файлов);
  - Архимед `frontierdoc_archimedes_dev_v0_1_0_v3_lustre_parity_r1.zip` SHA-256 `8e4c18dd14321fe82ca3eb3263a97a73aea43020f1abc943af3075a840fca61c` (16 файлов).
- **Изоляция:** `git diff cb012c1..HEAD -- src` = **0 байт**. Продакшен-код (`lib/`, `src/`, `packages/`, `priv/ui/`) не правился Zed — только применены пакеты.

## R-2 Waiver №1 — тест единой auth-шины (санкция Эгиды 2026-12-12, Вариант 2)

Файл `test/frontier_doc/stage1/unified_auth_s01_acl_test.exs`:
- **SHA до:** `5fec21a7e381b76c0584de3f30f1a97a6c5026658897bcc54dbfedb29d19c2b0` (из пакета Лапласа);
- **SHA после:** `040c6485cf94b8fed096e5ac32a89dd57aa3114fcf3e9a8e24e2ddca53971c91`.

Правки (только тест, без продакшен-кода):
1. `"p1"` → `"p01"`, `"p2"` → `"p02"` (5 вхождений: registration и login_cookie_headers) — обход базового `store.ex:167` (`byte_size(login) >= 3`), который давал `INVALID_LOGIN` и каскад из 31 падения.
2. `on_exit(...)` перенесён выше `Application.put_env` (сразу после сохранения `prev_*`) — env больше не утекает при сбое в `setup`.
3. Две проверки `data["doc_id"]` заменены на `owner_user_id == "u-p1"` и `content_visible == true` (GET-хендлер из пакета не возвращает `doc_id`). **ACL-проверки `P1 200 / P2 404 / XOR 401 / DELETE 405` не ослаблены**; возврат `doc_id` в GET — в пост-v3 окно.

## R-2 Waiver №2 — реестр гейтов 78 → 79 (санкция Эгиды 2026-12-12, Вариант 1)

`contracts/gates_registry_v1.json`: зарегистрирован 79-й гейт `verify_w2_3_live_crdt_and_presets` (`required_active`, owner `laplace`, `scripts/verify_w2_3_live_crdt_and_presets.py --require-lean`, 8 теорем Lean 4 + 16/16 RED_OK). Потолок `gates_registry_ceiling` поднят **78 → 79 ровно под этот гейт** Волны 2.3 `r2` (`7ecce88e…`). Гейт деградации UI Омы остаётся внутри `verify_ui_wiring_execution.py` (отдельный скрипт не плодится). Гейт подключён в `scripts/deepseek_flash_build_verify.sh`.

## Проверки (фактические)

| Проверка | Результат |
|---|---|
| `mix compile --force --warnings-as-errors` | PASS |
| `mix test` | **699 tests, 0 failures, 1 excluded** |
| `shared_contracts` gleam test (BEAM / JS) | **53/53 / 53/53** |
| `ui_lustre` gleam test (JS/Bun) | **32/32** |
| `verify_ui_wiring_execution.py` (+ self-test, ui_screens_v1) | `UI_WIRING_EXECUTION_OK` / `UI_SCREEN_SNAPSHOT_SELF_TEST_OK` (M1..M6) |
| `verify_w2_3_live_crdt_and_presets.py --require-lean` | `W2_3_LIVE_CRDT_PRESETS_VERIFY_PASS` (8 теорем, 16/16 RED) |
| `audit_lean_nontriviality_v66.py .` | `LEAN_NONTRIVIALITY_PASS` (30 файлов, 197 теорем, 0 нарушений) |
| `audit_gates_registry.py --repo-root .` | `GATES_REGISTRY_AUDIT_PASS total_gates=79` |
| `verify_gates_wired.py` | `GATES_WIRED_OK: 122 подключено, 8 с причиной` |
| Мобильное зеркало | 3/3 побайтового паритета (app.html + bundle + manifest) |
| `src/` diff | **0 байт** |

Полный конвейер `deepseek_flash_build_verify.sh` — `BUILD_AND_VERIFICATION_GREEN` (двухпроходной attestation: pass 1 генерирует attestation и падает `dirty_worktree`, pass 2 зелёный после коммита).
