# Пакет «Лапласа» для `v64.1.0`: `formal/OlapBalanceInvariants.lean` (`OB-01..OB-12`)

Основание: пакет «Синхрона» [№344](https://docs.google.com/document/d/1L-Bffu49pAaqhDsE5R2jy2wwYjXJFb22oAQQfzbfLJI/edit), дополнение [№343](https://docs.google.com/document/d/1V9uHvfpTPsdwDfaQjxdo1p-jLKQIjtA64-zD-yRpeGI/edit), уточнение [№337](https://docs.google.com/document/d/1WHMdSCO7UMkRPdPuXXvmujJ047oveD5zEdK7xvMZML4/edit) и Акт «Эгиды» [№342](https://docs.google.com/document/d/1bqN6mxempSkAA6OSlsNYBKqkYvDGZxCWbOQ3DaS-SyU/edit).

- **Слой I (ADR-001):** 32 модуля Gleam / 109 шифров / 33 базовые теоремы / 93 мутации **не затронуты**.
- **Счётчик теорем Lean 4.9.0:** `113 + 15 = 128` теорем (OB-13..OB-15 добавлены пакетом «Лапласа» №360) на `11` целях (`0` импортов, `0 sorry`, `0 axiom`, `0 native_decide`).
- **Целевая ветка:** `v64.1.0` (после выпуска `v64.0.0`).

## Быстрая проверка

```bash
python3 scripts/verify_olap_balance_invariants_v64_1.py
```

При наличии `lake` / Lean 4.9.0 в CI Zed:

```bash
lake build OlapBalanceInvariants
```
