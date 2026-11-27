# FrontierDoc v64.1.0 — Пакет контракта `olap_slice_v1` («Синхрон»)

Содержимое пакета (100% Clean-Room MIT, Zero-PII, Слой I ADR-001 не затронут):

- `schemas/olap_slice_v1.schema.json` — финальная JSON Schema (Draft 2020-12, `additionalProperties: false`, ≤ 16 КБ, целочисленный баланс `unit` + `scale_factor`, `direction: "ingest"`, `norm_catalog_version`, `idempotency_key`, `NO_NORM != ZERO_NORM`, канонический URN `source_ref` Нестора #339, 0 внешних сетевых URI в офлайне).
- `fixtures/manifest_13.json` и 13 фикстур (`fixture_00_valid.json` + 12 строго изолированных негативных фикстур `OLAP-F01..06` и `INJ-F01..06` по правилу 6.1 `AGENTS.md`).
- `scripts/verify_olap_slice_v1.py` — автономный Fail-Closed верификатор без внешних зависимостей (проверяет все 13 фикстур, изоляцию «1 условие = 1 код» и генерацию аудиторного события `SLICE_REJECTED`).

## Запуск самопроверки
```bash
python3 scripts/verify_olap_slice_v1.py
```
