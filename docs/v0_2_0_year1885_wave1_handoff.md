# Пакет `dev/v0.1.0` (ревизия r6) — Подлинный корпус 1885 г. (241 акт), Lean 4 (8 теорем, `spec_digest=a06c2be64f60`) и верификатор `18/18 RED_OK`

**Пакет:** `laplace_dev_v0_1_0_year1885` (ветка `dev/v0.1.0`, ревизия `r6`, Слой II, 0 правок в `src/`, Clean-Room MIT, `BUILD_APK=0`).
**Основание:** директивы Эгиды (`1885-strict-rules`, решение по Нестору №893), отчёт Нестора №893, живая проверка Zed (`6ff6722`).

## Изменения ревизии r6 (без правки `formal/*.lean` — квитанция Zed `a06c2be64f60` остаётся валидной!)
1. **`scripts/verify_v0_2_0_year1885_lean_and_scenario.py`:** добавлена поддержка `--self-test --repo-mode` (позволяет удалить временный корневой `manifest.json` из репозитория; мутация `M13_MISSING_MANIFEST_REJECTED` при этом сохранена).
2. **`contracts/imperial_year_1885_scenario_v1.json` и `scripts/ingest_nestor_1885_to_scenario.py`:**
   - честное поле `"target_release": "dev/v0.1.0"`;
   - для №3055 добавлены явные поля Эгиды: `excerpt_only: true`, `excerpt_basis: "ocr_header_939_chars"`, `full_charter_text_present: false`, `ui_label_ru: "939-знаковая выдержка (не полный текст Устава)"`;
   - для всех 13 карточек `source_provenance.archival_reference_cards` добавлены `verification_status: "unverified"`, `provenance_basis: "opisi_snippet_unopened"` (для `DOC-001` — `"ocr_header_939_chars"`) и `ui_label_ru`.
3. **`formal/ImperialYear1885SimulationInvariants.lean`:** не изменён ни на байт — живая квитанция Lean 4.9.0 из `6ff6722` (`spec_digest=a06c2be64f60`) остаётся 100% валидной.

## Команды в репозитории (без корневого `manifest.json`)
```bash
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --self-test --repo-mode
python3 -O scripts/ingest_nestor_1885_to_scenario.py --self-test
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root . --repo-mode --require-bpmn --receipt contracts/lean4_year1885_proof_receipt_v1.json
```
