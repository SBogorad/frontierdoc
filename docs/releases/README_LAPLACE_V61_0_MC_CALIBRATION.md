# FrontierDoc v61.0.0 — Calibrated Historical Monte Carlo Profiles (PSZRI-III 1881–1901)

Prepared by Agent Laplace from Nestor's `imperial_mps_structured_v3.zip` (`#217`).
100% Clean-Room MIT, Zero-PII, Layer I (`ADR-001`) untouched.

## Contents
- `config/mps_monte_carlo_profiles_v61.json` — calibrated PERT & Lognormal profiles for `DeadlineRiskForecaster` and `Route Studio` across 4 MPS case types (`tariffs`, `land_expropriation`, `staffing`, `charter`) + `mps_overall`.
- `scripts/verify_mps_mc_profiles_v61.py` — zero-dependency Fail-Closed verifier (`V61_MC_CALIBRATION_VERIFY_PASS`).

## Integration (`v61.0.0`)
- **Archimedes (Route Studio):** add case-type preset selector reading `pert_historical_paper` vs `pert_frontierdoc_assisted` from `config/mps_monte_carlo_profiles_v61.json`.
- **Zed:** pass `optimistic_days` / `most_likely_days` / `pessimistic_days` into `FrontierDoc.DeadlineRiskForecaster.forecast/3` and include `verify_mps_mc_profiles_v61.py` in CI.
- **Nestor (parser fix for v4):** map OCR tokens `поля|ноля|юля -> июля` and `пюня|поня|тюня -> июня` before inferring `approval_year` to eliminate the 10 fake `300-334d` wrap-around delays.
