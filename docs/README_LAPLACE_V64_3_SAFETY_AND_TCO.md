# Пакет «Лапласа» для `v64.3.0`: `formal/AgentSafetyAndFallbackInvariants.lean` (`8` теорем → итого `136`) и формула «стоп-фактора» TCO

Основание: Раздел 4 [Акта «Эгиды» №367](https://docs.google.com/document/d/1sX50fjLh63qrAzuzJHDQMaUxeu29lLcIgyBCVCYdtPE/edit) и пакет «Архимеда» [№368](https://docs.google.com/document/d/17Qe1_m69S0pT976rj-PnT4O0HMaEYwSnqVpPOfwOi80/edit).

- **Слой I (ADR-001):** `32` модуля Gleam / `109` шифров / `33` базовые теоремы / `93` мутации **не затронуты**.
- **Lean 4.9.0:** `formal/AgentSafetyAndFallbackInvariants.lean` (`0` imports, `0` sorry, `0` axiom, `0` native_decide) — `8` теорем (`KYA-01..03`, `T29-01..02`, `TBL-01..02`, `MC-01`), итог проекта: **`128 + 8 = 136` теорем на `12` целях**.
- **Экономика TCO:** `config/tco_stop_factor_policy_v64_3.json` — точная формула чистого эффекта, граничные пороги окупаемости и условие автоостановки (`<= 0 -> AUTO_STOP`) для `priv/ui/ai_firewall_tco_widget.js`.

## Запуск проверки

```bash
python3 scripts/verify_agent_safety_and_fallback_v64_3.py --require-lake
```
