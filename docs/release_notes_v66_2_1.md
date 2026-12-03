## v66.2.1 — ADR-008 Шаг A: пометка тавтологий без удаления, вынос прикладных спецификаций и первый дифференциальный тест Lean ↔ Gleam

Релиз закрывает первый шаг ADR-008: формальные доказательства перестают быть «зелёными по пустоте», но при этом **ни одна теорема не удалена** — они помечены как `@[deprecated]` и остаются доказуемыми. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что вошло

- **63 тавтологии помечены `@[deprecated]`.** Манифест `contracts/adr008_deprecated_63_tautologies.json` и идемпотентный `scripts/apply_adr008_step_a_deprecations.py` (`marked=63`, `missing=[]`). Удаления нет — только аннотация с причиной и ссылкой на замену.
- **Блокирующий аудит T1–T4.** `scripts/audit_lean_nontriviality_v66.py` → `LEAN_NONTRIVIALITY_PASS`: 20 файлов, **94 активные содержательные теоремы**, 63 в `@[deprecated]`, 0 нарушений, 0 `sorry`. Новые пустые теоремы блокируются.
- **Прикладные спецификации вынесены из ядра:** `formal/applied/CrewBriefingSpec.lean` и `formal/applied/BeamMailboxBackpressureSpec.lean`.
- **Первый дифференциальный тест Lean ↔ Gleam.** `formal/ExecutableDocGraphModel.lean` + `scripts/diff_test_lean_vs_gleam_parity_v66.mjs`: **181/181** на кейсах `DG-E-001..DG-E-181`, 0 расхождений; все три контрольные RED-мутации пойманы (`M1_drop_moreq` 90, `M2_drop_cumulative` 114, `M3_drop_link` 60).
- **SBOM без `UNKNOWN_LICENSE`.** 13 gleam-зависимостей закрыты по полю `licences` их собственных `gleam.toml` (`splitter` Apache-2.0 — совпало с Hex.pm, `lustre`/`rsvp` MIT, остальные Apache-2.0).
- **Sidecar'ы карты.** Найдена и закрыта рассинхронизация: `imperial-map.html` был `5d5e7bad…`, а `.sha256` — `2de49f52…` от v66.2.0 (`17c76ed` поднял версию карты, но не пересчитал sidecar). Оба sidecar'а пересчитаны; `scripts/verify_sidecars.py` включён в конвейер **после обновления версии карты**, **перед аттестацией** и в `pre_commit_guard.sh`.
- **Правило «один агент — один git worktree»** (`CONTRIBUTING.md` §4.0) и сверка Слоя I в `pre_commit_guard.sh` до и после мутационного прогона — против повторной утечки мутации в Слой I (F-12).

### Проверки

| Гейт | Результат |
| --- | --- |
| `mix test` | 396 / 0 |
| `gleam test` | 91 / 0 |
| `audit_lean_nontriviality_v66.py` | PASS (94 активных / 63 deprecated / 0 нарушений) |
| `diff_test_lean_vs_gleam_parity_v66.mjs` | 181/181, 3/3 RED |
| `verify_v66_2_1_adr008_step_a_pack.py` | PASS (11/11 теорем) |
| `supply_chain_deny_and_sbom.py` | PASS, 0 unknown |
| `p5_fail_closed_v66.mjs --strict-codes` | 0/37 P5, 0/11 P6d |
| `verify_sidecars.py` (+`--zip`) | SIDECARS_OK, 9 файлов, 4 пары зеркал |
| `verify_interop_bus_contract.py` | V1_4 PASS |
| `parity_corpus_verify.py` | 207/207 |
| `check_architecture_gates.py` (+`--zip`) | OK, Слой I PASS |
| `dlp_cleanroom_gate.py` (+`--zip`) | OK, 0 `.pyc` |
| `mutation_verify.py` | 93/93 |
| `verify_attestation.py --zip` / `ZIP_SIG` | OK / 2 подписи |

**Паритет ZIP ↔ APK:** `app.js` `902a939c…`, карта `5d5e7bad…`, мост `21dd0673…` — побайтово равны.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_2_1_russian_ui.zip` (683 файла) | 4 019 569 | `0ced8751a620c44c17dc882a75b46d832fa9a969e79b5ccfc9ec0b0a1b702ffe` |
| `frontierdoc-offline-v66.2.1.apk` | 4 621 517 | `235d68ea92ac38b52c0891e6ef2306e9a15f73de564d356e65cde85bf1ad6625` |
| `deploy_manifest_v66.2.1.json` | — | `6af2e81d514fcdc18a94bf3de9cd91558b3d77bb02fa49179fedc91d0d622b06` |

- APK: `versionCode` 66201, `versionName` 66.2.1 (API 36).
- ZIP подписан дважды: `zed` + `droid`.
- `tree_sha256` = `41a5dc5d6bfc94e1c3345039fa5a143785272b470383f3d5f31543f16104eb57`, родитель — ZIP v66.2.0 `3e151c9f…`.
- `mutation_score` = 93/93.
- Коммит релиза: **`fee6969c`** (тег `v66.2.1` указывает строго на него).

### Ограничения

- Рефери шины (`ReleaseArtifactVerifier`, `AuthBusVerifier`, `InteropBusReferee`) присутствуют и проверены статически; продакшн HTTP-ручки шины появятся в v66.2.2.
- `formal/` содержит 63 помеченные тавтологии; их физическое удаление — ADR-008 Шаг B в v66.2.2.
- Проект не готов к промышленной эксплуатации (см. `SECURITY.md`).