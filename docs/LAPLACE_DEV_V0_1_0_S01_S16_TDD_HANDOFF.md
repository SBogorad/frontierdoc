# Handoff: S-01 & S-16 Test-First контур (dev/v0.1.0, Лаплас)

- **Основание:** `2026-12-08-dev-v0.1.0-aegis-task-laplace-archimedes-s01-s16-tdd`
- **Ветка:** строго `dev/v0.1.0` (`release_tag_freeze: BY_OWNER_ONLY`, `BUILD_APK=0`, `src/` заморожен по ADR-001)
- **Лицензия:** Clean-Room MIT | **Пересечения со сборкой 1885:** `0`

## Состав пакета (`frontierdoc_laplace_dev_v0_1_0_s01_s16_tdd_r1.zip`)

1. `contracts/s01_document_registry_acceptance_v1.json` — эталонный контракт S01-T1..T6 (ТЗ №37 §17) + общий `ui_card_fixture` (6 разделов ТЗ №37 §7 + граф веток/конфликтов B-10) для прототипа Архимеда.
2. `contracts/s16_process_graph_acceptance_v1.json` — эталонный контракт S16-T1..T6 (ТЗ №39 §17), `ui_in_v1: false` (§4.2), циклический + ромбовидный эталонный граф (`P-PRE -> P-A`, цикл `P-A -> P-B -> P-C -> P-A`, ромб `P-A -> {P-B, P-C} -> P-D`) и DLP-векторы 152-ФЗ (ФИО/СНИЛС/паспорт).
3. `formal/S01DocumentRegistryInvariants.lean` — 6 теорем Lean 4.9.0 core (0 импортов, 0 `sorry`/Mathlib), `spec_digest_sha256 = b883a47ebb39`.
4. `formal/S16ProcessGraphInvariants.lean` — 6 теорем Lean 4.9.0 core (0 импортов, 0 `sorry`/Mathlib), `spec_digest_sha256 = 4b4b1d4c76bd`.
5. `scripts/verify_dev_v0_1_0_s01_s16_tdd.py` — stdlib-верификатор (`python3 -O`), дифф-проверка обхода графа, DLP-гейта, `spec_digest`, 15 RED-мутаций (`--self-test` и `--self-test --repo-mode`) и `--run-lake` / `--require-lake`.
6. `test/frontier_doc/s01_registry/s01_acceptance_tdd_test.exs` — RED -> GREEN ExUnit-каркас (S01-T1..T6) под гексагональные порты ADR-009 (`@moduletag :s01_s16_tdd`, `@moduletag :tdd_red_pending`).
7. `test/frontier_doc/s16_process_graph/s16_acceptance_tdd_test.exs` — RED -> GREEN ExUnit-каркас (S16-T1..T6) под гексагональные порты ADR-009 (`@moduletag :s01_s16_tdd`, `@moduletag :tdd_red_pending`).
8. `manifest.json` — SHA-256 всех файлов пакета (не коммитится в корень репо благодаря `--repo-mode`).

## Команды проверки (Zed / Hermes / Архимед)

```bash
# 1. Изолированная проверка пакета (с manifest.json)
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root .
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --self-test

# 2. В репозитории dev/v0.1.0 (без root manifest.json) + живой Lean 4.9.0
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --repo-mode --require-lake
python3 -O scripts/verify_dev_v0_1_0_s01_s16_tdd.py --repo-root . --self-test --repo-mode

# 3. Целевой TDD-прогон Hermes (RED до реализации lib/frontier_doc/{s01_registry,s16_process_graph} -> GREEN после)
mix test --only s01_s16_tdd
```
