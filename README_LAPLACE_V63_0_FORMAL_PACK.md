# FrontierDoc v63.0.0 — Formal Invariants & Policy Pack (`Laplace`)

Aligned with Contract rev. 2 (`#258`/`#259`), PSV Initiative Spec (`#270`), and Zed build notes (`#274`).
100% Clean-Room MIT, Zero-PII, Layer I (`ADR-001`: `32/109/33/93`) untouched.

## Contents
1. `formal/ProcessGraphAndProtocolInvariants.lean` — 12 zero-import Lean 4.9.0 theorems (`PG-01..PG-12`), bringing project total from `101` to **`113` theorems** on `10` targets.
2. `config/process_graph_policy_v63.json` — single canonical policy filename (`#274` 2.1), binding `mps_monte_carlo_profiles_v62.json`, thresholds, 7-type artifact matrix, and `ORDER/LETTER/NORMATIVE` rules.
3. `scripts/verify_process_graph_and_exchange.py` — zero-dependency Fail-Closed verifier testing all `PR-F01..PR-F05`, `PRT-F01..PRT-F06`, and `#270` addressing rules.

## Integration for Zed (`release/v63.0.0`)
1. Unpack into repo root.
2. Add `lean_lib ProcessGraphAndProtocolInvariants where roots := #[\`formal.ProcessGraphAndProtocolInvariants]` (matching existing companion targets in `lakefile.lean`) and run `lake build ProcessGraphAndProtocolInvariants` (`12/12`, total `113` theorems).
3. Run `python3 scripts/verify_process_graph_and_exchange.py` (`V63_PROCESS_GRAPH_AND_EXCHANGE_VERIFY_PASS`).
