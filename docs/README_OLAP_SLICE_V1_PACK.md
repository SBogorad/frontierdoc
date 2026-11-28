# FrontierDoc v64.2.0 — Пакет контракта `olap_slice_v1` («Синхрон»)

Содержимое пакета (100% Clean-Room MIT, Zero-PII, Слой I ADR-001 не затронут):

- `schemas/olap_slice_v1.schema.json` — финальная JSON Schema (Draft 2020-12, `additionalProperties: false`, ≤ 16 КБ, 0 свободных текстовых полей, целочисленный баланс `unit` + `scale_factor`, `NO_NORM != ZERO_NORM`, канонический URN `source_ref` #339), увязанная с:
  - паспортом данных `dataset_passport_v1` (`passport_version`, `dataset_passport_sha256`, #343);
  - паспортом воспроизводимости `experiment_passport_v1` (`experiment_passport_sha256`) и 3-классным `data_freshness` (`operational_slice` / `normative_catalog` / `historical_archive`, #355/#358);
  - криптоподписью агента `agent_kya` (`agent_id`, `key_id`, `key_status: "active"`, `Ed25519`, `signed_payload_sha256`, `signature_b64`, `human_sponsor_id`, #358) — совместимой с офлайн-импортом без HTTP-заголовков.
- `fixtures/manifest_13.json` и 13 фикстур (`fixture_00_valid.json` + 12 изолированных негативных фикстур `OLAP-F01..06` и `INJ-F01..06` по правилу 6.1).
- `scripts/verify_olap_slice_v1.py` — автономный Fail-Closed верификатор (Python 3 stdlib, 0 внешних зависимостей).

## Самопроверка
```bash
python3 scripts/verify_olap_slice_v1.py
```
