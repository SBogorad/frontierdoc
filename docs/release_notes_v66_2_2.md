## v66.2.2 — ADR-008 Шаг B завершён, HTTP-ручки шины подключены

Релиз закрывает формальный долг: 63 тавтологии удалены, 32 теоремы ядра заменены содержательными доказательствами. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что вошло

- **ADR-008 Шаг B завершён.** Ядро `formal/FrontierDocInvariants.lean` — **33 активные содержательные теоремы**, 0 `@[deprecated]`, 0 `sorry`, 0 `axiom`, 0 `native_decide`. Замены: 1 сохранённая, 10 промоутированных из `CoreTransitionInvariants.lean` / `CleanCoreReplacementInvariants.lean`, 22 новых (индуктивные/переходные и контрпримерные). `lake build` (Lean 4.9.0) — успешно.
- **Итого по проекту: 126 содержательных теорем** в 20 файлах, тавтологий нет. README и витрина обновлены на честный счётчик.
- **HTTP-ручки шины подключены:** `forward("/api/bus")` → `BusRouter`; `POST /api/bus/events` и `GET /api/ws-ticket` до этого были недостижимы (модуль в поставке, маршрута нет). Сняты два compile-блокера в `bus_router.ex`.
- **FsaLeakGate:** независимый расчёт `leaked_secrets_zero` через `dlp_cleanroom_gate.py` — гейт утечек не доверяет собственному счётчику.
- **`contracts_and_bus_spec v1_6`:** контракт, схемы, фикстуры (включая трассу итогового состояния), валидатор Гейта 4 — PASS.
- **`docs_as_code_sync` без магических чисел:** счётчики компаньонов выводятся из манифеста ADR-008 (`base − удалённые`).

### Честный статус: HTTP-цикл шины — Waiting

Сквозной подписанный HTTP-цикл (`POST /api/bus/events` → 200, `GET /api/bus/ws-ticket` → 200) **в этом релизе не подтверждён**. Живой прогон на VPS (Orca, №668) вскрыл четыре дефекта контракта `BusRouter`:

1. подпись и метаданные читаются из `body["headers"]`, а не из реальных HTTP-заголовков `conn.req_headers`;
2. `body_sha256` считается по телу, включающему поля подписи — циклическая зависимость;
3. числовой `timestamp` приводит к `FunctionClauseError` → HTTP 500;
4. путь ws-ticket расходится с `forward "/api/bus"`.

Ручки закрыты fail-closed (401/503), **уязвимости нет** — не работает именно сквозной цикл. Хотфикс — **v66.2.3** (Hermes, решение №669). До него зеркало «Беседы» в shadow-week **не снимается**.

### Проверки

| Гейт | Результат |
| --- | --- |
| `mix test` | 405 / 0 |
| `gleam test` | 91 / 0 |
| `lake build` | успешно |
| `audit_lean_nontriviality_v66.py` | PASS (126 активных, 0 deprecated, 0 нарушений) |
| `docs_as_code_sync.py` | OK, порог ядра 33/33 без ослабления |
| `p5_fail_closed_v66.mjs --strict-codes` | 0/37 P5, 0/11 P6d |
| `dlp_cleanroom_gate.py` (+`--zip`) | OK, 0 `.pyc` |
| `supply_chain_deny_and_sbom.py` | PASS, 0 unknown |
| `verify_sidecars.py` (+`--zip`) | SIDECARS_OK |
| `check_architecture_gates.py` (+`--zip`) | OK, Слой I PASS |
| `verify_attestation.py --zip` / `ZIP_SIG` | OK / 2 подписи |

**Паритет ZIP ↔ APK:** `app.js` `902a939c…`, карта `39563ec2…`, мост `21dd0673…` — побайтово равны.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_2_2_russian_ui.zip` (695 файлов) | 4 039 947 | `da0ae87902642cc6143b7c8f934e8bbcae875789bf414e28b4e29ed1c52145f4` |
| `frontierdoc-offline-v66.2.2.apk` | 4 621 378 | `69ea1ae20dcfdfb893b387ce4f6899d838569694905282e9444312566e073868` |
| `deploy_manifest_v66.2.2.json` | — | `2629a0c6837f5d21a8bee605a32393f13e671e0e66dd941a5b57cda25d8b2ab8` |

- APK: `versionCode` 66202, `versionName` 66.2.2 (API 36).
- ZIP подписан дважды: `zed` + `droid`.
- `tree_sha256` = `697a7be5ea099b97cc326ace94b4ca18a9c0dce290cfd1ea424697b8b224a670`, родитель — ZIP v66.2.1 `347a014f…`.
- `mutation_score` = 93/93.
- Коммит релиза: **`e44bc32d`** (тег `v66.2.2` указывает строго на него).

### Известное расхождение инструментов

Два аудитора тавтологий расходятся на двух заменах ядра: Python T1–T4 даёт 0 нарушений, Elixir-аудитор помечает `version_transition_strict_and_rejects_stale` и `mailbox_admit_preserves_bound_and_rejects_full` как `:def_conjunct_projection`. Зафиксировано для «Лапласа» (усилить доказательства) и Hermes (уточнить правило).

### Ограничение

Проект не готов к промышленной эксплуатации (см. `SECURITY.md`).