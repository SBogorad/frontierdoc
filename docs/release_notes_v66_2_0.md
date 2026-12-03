## v66.2.0 — P6d, формальная чистка, supply-chain и защита входа

Релиз закрывает инженерные долги вокруг числовой корректности графа, качества формальных доказательств и гигиены поставки. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что вошло

- **P6d: отрицательные суммы соседей.** Патч применён к `priv/ui/docgraph_bridge.js` **и** синхронно к зеркалу APK. `broadcasted`-сосед с отрицательной суммой больше не проходит как «чисто»: даётся `ENGINE-INCOMPLETE`. Пробник `p5_fail_closed_v66.mjs --strict-codes`: **0 из 37 по P5 и 0 из 11 по P6d**.
- **Формальная чистка (пакет «Лапласа»).** 63 из 140 теорем помечены как тавтологии (T1 49, T2 4, T3 10), добавлены замены с контрпримерами (`CleanCoreReplacementInvariants.lean`), верификатор пакета — 3/3.
- **Supply chain и безопасность агентов.** `config/supply_chain_deny.json`, deny + SBOM (**GREEN 5/5, 6/6 контрольных мутаций пойманы**), 4 Lean-теоремы без `sorry`.
- **Защита входа (Hermes).** `LlmInputGuard` (EEx/predicates/MaybeSent), `FormalTautologyAudit`, единый канон BUS-06 в `InteropBusReferee` — `sha256` от **декодированных** байт ed25519, `X-Timestamp` до чтения ключа, `VerifiedActor`, `bridge_only`.
- **`interop_event_v1` v1.4 (без отката BUS-06).** Из пакета «Синхрона» взяты контракт, схема, верификатор и фикстуры; рефери оставлен версией Hermes, в него добавлены **REF-10** (приёмка, затрагивающая `formal/`, требует `tautology_audit_passed`) и **MaybeSent** (`maybe_sent/1`, `reconcile_maybe_sent/2`). Верификатор: `V66_INTEROP_BUS_CONTRACT_V1_4_VERIFY_PASS`.
- **DLP / Clean-Room гейт.** `scripts/dlp_cleanroom_gate.py` проверяет реальные ПДн (СНИЛС с контрольным числом, карты по Луну с IIN), ключи и токены, локальные пути `/home/<user>/` и `C:\Users\<user>\`, служебные термины вне белого списка. Подключён как git pre-commit, шаг `pre_commit_guard.sh` и шаг `make verify-release`; в ZIP — **0 файлов `.pyc`**.
- **`tree_sha256` учитывает `site/`** — витрина стала частью провенанса.

### Проверки

| Гейт | Результат |
| --- | --- |
| `mix test` | 396 / 0 |
| `p5_fail_closed_v66.mjs --strict-codes` | 0/37 P5, 0/11 P6d |
| `ui_path_probe_v66_failclosed.js` / `ui_path_probe_v66.js` | OK / exit 0 |
| `test_v66_1_ui_sections.mjs` | PASS |
| `verify_interop_bus_contract.py` | V1_4 PASS |
| `dlp_cleanroom_gate.py` (+`--zip`) | OK, 0 `.pyc` |
| `verify_gates_wired.py` | 53 подключено, 5 объяснены |
| Gate 4 / корпус паритета | PASS / 207/207 |
| `check_architecture_gates.py` (+`--zip`) | OK, Слой I PASS |
| `docs_as_code_sync.py` | OK |
| `mutation_verify.py` | 93/93 (отдельно от упаковки) |
| `verify_attestation.py --zip` / `ZIP_SIG` | OK / 2 подписи |

Все проверки продублированы на распакованном ZIP в пустом `/tmp`.

**Паритет ZIP ↔ APK:** `app.js` 228 995 Б `902a939c…`, карта v9.1 1 775 535 Б `2de49f52…`, мост 23 599 Б `21dd0673…` — побайтово равны.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_2_0_russian_ui.zip` (671 файл) | 3 988 108 | `3e151c9fdd2d59e8b9db2fbaee63b1340431034354130f855d12670455a9d503` |
| `frontierdoc-offline-v66.2.0.apk` | 4 621 521 | `db57079a58be4b53d0aaff53a62f29cbfe3dff4a481b2176d46ad6152f85d3ac` |
| `deploy_manifest_v66.2.0.json` | — | `d95d731240233f39478ca461bda410536470b72bb978b01080d6eeeebcebddd9` |

- APK: `versionCode` 66200, `versionName` 66.2.0 (API 36).
- ZIP подписан дважды: `zed` + `droid`.
- `tree_sha256` = `6d5baed5bd8c40f76886ff5bd0fd15e80223def5728f3a1cc2b11a9d428be0fd`, родитель — ZIP v66.1.2 `17ddf8db…`.
- `mutation_score` = 93/93.
- Коммит релиза: **`4d318192`** (тег `v66.2.0` указывает строго на него), влит в `main` как `dfe2d0d`.

### Известные ограничения

- `audit_lean_nontriviality_v66.py` на дереве даёт 63 помеченные тавтологии — это и есть предмет пакета чистки; замены поставлены, но сами 63 теоремы в 14 файлах ещё не переписаны. В блокирующий конвейер не ставится, чтобы известный дефект не выглядел регрессией сборки.
- SBOM даёт `UNKNOWN_LICENSE` для `gleam:splitter@1.3.0` — закрывается в v66.2.1 (Apache-2.0 по данным Hex.pm).
- Проект не готов к промышленной эксплуатации (см. `SECURITY.md`).