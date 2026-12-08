# Волна 1 (`v0.2.0`, финальный v1.5) — Подлинный корпус 1885 года (241 акт Нестора №893), Lean 4 (8 теорем, регламент 1811 г. в гейте) и верификатор `18/18 RED_OK`

**Пакет:** `laplace_v0_2_0_year1885_lean_and_scenario` (v1.5.0, Слой II, 0 правок в `src/`, Clean-Room MIT, `BUILD_APK=0`).
**Основание:** `2026-12-08-v0.2.0-aegis-team-broadcast-1885-strict-rules`, `2026-12-08-v0.2.0-aegis-nestor-clarification-1885-gigachat-audit`, отчёт Нестора №893 (`imperial_year1885_archive_v1.zip`, SHA-256 `babb31c108700aed2b2f22b87e3f81d1104a0288a65e61f0ca3996c35eb52ce0`).

## Состав и ключевые изменения финального v1.5
1. **`contracts/imperial_year_1885_scenario_v1.json` (241 подлинный акт, 0% синтетики):**
   - Собран детерминированным `ingest_nestor_1885_to_scenario.py` напрямую из `imperial_year1885_archive_v1.json` (JSON SHA-256 `9e692c1aa3702e70d94ab95fe6743b57c490176da1f9448d949f3e1acaca7b7e`).
   - Закрыты **все 12 месяцев 1885 г.** (от 9 до 29 актов/мес), диапазон ПСЗРИ-III Т. 5 `2650..3420` строго внутри `[2643, 3435]`, выделен слой `mps_railways_1885` (19 актов МПС/ж/д, включая №2677 и №3055) и `other_ministries_1885` (222 акта).
   - У каждого из 241 события сохранён дословный текст (`text_verbatim`) и его криптографический `text_sha256` (`241/241` совпадений). В `source_provenance` сохранены `archival_reference_cards` (включая честный статус `unverified_text` для цитаты ст. 1 №3055 и `unverified` для шифров РГИА/ЦГИА) и `exclusion_notes` (№3056 исключён как датированный 1900 г.; №3261 исключён из-за отсутствия месяца).
   - События содержат поля совместимости для UI Волны 3 (Архимед): `sender_role`/`approver_role` + `from_role`/`to_role`, `expected_verdict`/`verdict`, `expected_block_reason`/`block_reason`.
2. **`formal/ImperialYear1885SimulationInvariants.lean` (8 теорем, чистый Lean 4.9.0 core, 0 импортов, 0 `sorry`):**
   - **Закрыт Qwen MEDIUM-02:** `docKind`, `urgency`, `isForInfoOnly`, `passedDesk` подключены прямо в `SimEvent`, `evaluateFrontierGate` (теперь реально возвращает `.blocked .desk_bypass_forbidden`) и `stepHash`.
   - **Теорема 5 (`negative_cases_blocked_fail_closed`):** проверяет все 3 негативных кейса — `caseN1May` (ранг), `caseN2June` (Пропп), `caseN3DeskBypass` (обход стола 1811 г.).
   - **Теорема 7 (`desk_routing_invariant_1811`):** доказывает свойства предиката 1811 г. и сквозную блокировку в `evaluateFrontierGate`.
   - **Теорема 8 (`strict_year1885_pszri_bounds`):** №3056 (1900 г.) заменён на подлинный Именной указ МПС 1885 г. **№2677** (`1885-01-18`) рядом с **№3055** (`1885-06-12`).
   - *Оговорка по `stepHash`:* модельный алгебраический комбайнер всех полей решения для доказательства ассоциативности `step` vs `run`; боевая цепь использует SHA-256 (`merkle_log` / `tlog_rfc6962`).
3. **`scripts/ingest_nestor_1885_to_scenario.py` (`6/6`, включая `T5_E2E_INGEST_INTO_VERIFIER_PASS` и `T6_REAL_NESTOR_SCHEMA_SHORT_TITLE_SHA256_PASS`).**
4. **`scripts/verify_v0_2_0_year1885_lean_and_scenario.py` (`18/18 RED_OK`):** по умолчанию проверяет строгий 1885 корпус (`241/241` `text_sha256`, `0%` синтетики, `2643..3435`, регламент 1811 г., `manifest.json` fail-closed).

## Команды для Волн 2–4 (Hermes, Архимед, Zed)
```bash
# Самотесты верификатора (18/18 RED_OK) и импортёра (6/6):
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --self-test
python3 -O scripts/ingest_nestor_1885_to_scenario.py --self-test

# Полная проверка пакета (или в репозитории с --repo-mode --require-bpmn):
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root .
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root . --repo-mode --require-bpmn

# Zed — живой Lean 4.9.0 и выпуск квитанции (fail-closed при rc != 0):
python3 -O scripts/verify_v0_2_0_year1885_lean_and_scenario.py --repo-root . --repo-mode --require-bpmn --run-lake --write-receipt contracts/lean4_year1885_proof_receipt_v1.json --receipt contracts/lean4_year1885_proof_receipt_v1.json

# Пересборка сценария из архива Нестора:
python3 -O scripts/ingest_nestor_1885_to_scenario.py --nestor-json imperial_year1885_archive_v1.json --out contracts/imperial_year_1885_scenario_v1.json
```
