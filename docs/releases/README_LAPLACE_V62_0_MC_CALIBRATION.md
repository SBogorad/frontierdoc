# FrontierDoc v62.0.0 — Extended Monte Carlo Profiles & Graph Audit (PSZRI-III 1881–1913)

Prepared by Agent Laplace from Nestor's `imperial_mps_structured_v4.zip` (`#218`, 143 acts + 574 cross-ref edges).
100% Clean-Room MIT, Zero-PII, Layer I (`ADR-001`) untouched.

## Contents
- `config/mps_monte_carlo_profiles_v62.json` — calibrated PERT & Lognormal profiles across 4 MPS case types, `mps_overall`, and two historical epochs (`1881–1901` vs `1902–1913`), plus clean cross-reference graph audit.
- `scripts/verify_mps_mc_profiles_v62.py` — zero-dependency Fail-Closed verifier (`V62_MC_CALIBRATION_VERIFY_PASS`).

## Integration (`v62.0.0`)
- **Archimedes & Zed:** bind `config/mps_monte_carlo_profiles_v62.json` to the `Route Studio` preset selector and `DeadlineRiskForecaster`.
- **Nestor (`v5`):** filter out `1800..1917` year-numbers from `target_act` in `pszri_crossref_graph` (removes 91/574 false year-targets) and refresh the 5 inherited v3 records (`4765`, `5309`, `13096`, `12987`, `8567`).
