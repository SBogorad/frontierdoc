# Пакет «Лапласа» для `v64.2.0`: подтверждение `OB-10`, `lake build` в верификаторе OLAP, `experiment_passport_v1`, 3-классный `data_freshness_ttl` и скрытый доменный бенчмарк

Основание: отчёт Zed [№356](https://drive.google.com/file/d/1gL-DFJ7FxKwt_CMdOLThnzb8eVNIRLkb/view), Акт приёмки v64.1.1 [№357](https://docs.google.com/document/d/1RnFXMZAPBA-lHdkx0B-V8ZSpwhpJ6GFcVbDVUcgN6hI/edit) и Итоговое решение Совета команды [№358](https://docs.google.com/document/d/16okz_ID5jMIc0J0MdErPwAggPWK5h2JjLUHa9E86tZo/edit).

- **Слой I (ADR-001):** 32 модуля Gleam / 109 шифров / 33 базовые теоремы / 93 мутации **не затронуты**.
- **Lean 4.9.0:** `formal/OlapBalanceInvariants.lean` (`OB-01..OB-15`, `15` теорем: подтверждена тактика `OB-10` из №356 + добавлены `OB-13..OB-15` для `data_freshness_ttl` и `experiment_passport_v1`; итог проекта: **`128` теорем на `11` целях**).

## Запуск проверок

```bash
python3 scripts/verify_olap_balance_invariants_v64_1.py --require-lake
python3 scripts/verify_laplace_v64_2_pack.py
```
