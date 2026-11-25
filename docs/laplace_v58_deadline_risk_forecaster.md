# FrontierDoc v58.0.0 — Stochastic Deadline Risk Forecaster (`Laplace`)

Companion module to `FrontierDoc.PreMeetingAnalyzer` (`#174`).
Zero file overlap with Archimedes' `DocumentActor` ETS read-cache and UI wiring patch.
100% Clean-Room MIT, Zero-PII, Layer I (`ADR-001`: `src/*.gleam` and `formal/FrontierDocInvariants.lean`) untouched.

## Contents
1. `formal/DeadlineRiskInvariants.lean` — 7 zero-import Lean 4.9.0 theorems (`DR-01..DR-07`).
2. `lib/frontier_doc/deadline_risk_forecaster.ex` — `FrontierDoc.DeadlineRiskForecaster.forecast/3` (exact integer risk score + deterministic xorshift64* Monte Carlo P50/P90 + DAG cascade delay + safe reassignment under 85% cap).
3. `test/deadline_risk_forecaster_test.exs` — 5 ExUnit tests covering `DR-01..DR-07`, cascade delays, 85% cap enforcement, and deterministic seed replay.
4. `scripts/verify_deadline_risk_forecaster.py` — zero-dependency Fail-Closed verifier.

## Integration for Zed (`release/v58.0.0`)
1. Unpack into repository root.
2. Add `DeadlineRiskInvariants` target to `lakefile.lean` and run `lake build DeadlineRiskInvariants` (separate counter `DeadlineRisk: 7/7`, total Lean 4.9.0 theorems `77 + 7 = 84`).
3. Run `mix test test/deadline_risk_forecaster_test.exs` and `python3 scripts/verify_deadline_risk_forecaster.py`.
