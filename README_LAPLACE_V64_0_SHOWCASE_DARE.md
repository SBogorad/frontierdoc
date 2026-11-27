# FrontierDoc v64.0.0 — Showcase D.A.R.E. & Monte Carlo Bindings (`Laplace`)

Aligned with Aegis Act `#342`, Spec `#316`, and Nestor's Showcase `#341` (`imperial_showcase_texts_v64.json`).
100% Clean-Room MIT, Zero-PII, Public Domain pre-1917, Layer I (`ADR-001`) untouched.

## Contents
1. `config/imperial_showcase_dare_v64.json` — structured D.A.R.E. (`FACT` / `CONVENTION` / `UNKNOWN`) + individual `monte_carlo_profile_id` bindings across the 7 calibrated `v62` profiles for all 27 decrees.
2. `scripts/enrich_showcase_dare_v64.py` — deterministic enricher that automatically re-runs on Nestor's `v2` (when `№ 37636` and updated profile IDs arrive).
3. `scripts/verify_showcase_dare_v64.py` — zero-dependency Fail-Closed verifier (`V64_SHOWCASE_DARE_VERIFY_PASS`).

## Integration (`v64.0.0`)
- **Archimedes:** embed `config/imperial_showcase_dare_v64.json` into `priv/ui/` and `sw.js` PRECACHE alongside `imperial_showcase_texts_v64.json` so the reader displays D.A.R.E. cards («Норма vs Привычка») and the 1-click «Смоделировать в Монте-Карло» button populates the exact calibrated profile.
- **Zed:** include `scripts/verify_showcase_dare_v64.py` in CI (`V64_SHOWCASE_DARE_VERIFY_PASS`). When Nestor publishes `v2`, re-run `enrich_showcase_dare_v64.py` in 1 command.
