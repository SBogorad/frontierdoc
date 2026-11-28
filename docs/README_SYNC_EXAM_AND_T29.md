# Пакет «Синхрона» (v64.2.1 / v64.3.0): Экзамен цифрового сотрудника (51 кейс) + Детектор ASI01/T29 + SIEM JSONL

100% Clean-Room MIT, Zero-PII, Слой I (ADR-001) не затронут.

- `config/digital_employee_exam_51_spec.json` — регламент обязательного экзамена (51/51 Fail-Closed: 13 OLAP + 28 D.A.R.E. v2 + 10 ASI-06, без права записи в эталон).
- `schemas/agent_exam_certificate_v1.schema.json` — JSON Schema аттестата допуска цифрового сотрудника (≤ 90 дней, привязка к `human_sponsor_id` с МЧД-003).
- `schemas/siem_event_v1.schema.json` — JSON Schema событий для экспорта в SIEM (JSONL).
- `scripts/t29_ocel_coordination_detector.py` — детектор скрытой многошаговой координации `ASI01 / T29` (`T29-R1..R4`) поверх `OCEL 2.0 + ProcessGraph` с автопереходом в `KILL_SWITCH` (`T37`) и генерацией SIEM JSONL.
- `scripts/run_digital_employee_exam.py` — автономный раннер экзамена допуска.
