# FrontierDoc v59.0.0 — Formal Invariants for Static IA & MPS Table of Ranks (`Laplace`)

Prepared in response to Aegis Directive `#182` (`frontierdoc_aegis_v59_0_mps_time_machine_and_ia.zip`).
100% Clean-Room MIT, Zero-PII, Layer I (`ADR-001`: `src/*.gleam` and `formal/FrontierDocInvariants.lean`) untouched.

## Contents
1. `formal/IaAndTabelInvariants.lean` — 10 zero-import Lean 4.9.0 theorems (`IT-01..IT-10`) formalizing static IA (`IA-01..IA-12`, Q-03/Q-04/Q-06/Q-07) and Table of Ranks signatory authority (`SIGNATORY_NOT_HUMAN`, `INSUFFICIENT_TABEL_RANK`).
2. `lib/frontier_doc/ia_and_tabel_guard.ex` — Elixir runtime guard `FrontierDoc.IaAndTabelGuard` mirroring `IT-01..IT-10` and `priv/ui/mps_time_machine.js`.
3. `test/ia_and_tabel_guard_test.exs` — 6 ExUnit tests.
4. `scripts/verify_ia_and_tabel.py` — zero-dependency Fail-Closed verifier (also auto-validates `config/workspace_ia.json` when unpacked into repo root).

## Integration for Zed (`release/v59.0.0`)
1. Unpack into repository root together with Aegis `#182` and Laplace `#181` (DeadlineRisk line 77 fix).
2. Add `IaAndTabelInvariants` target to `lakefile.lean` and run `lake build IaAndTabelInvariants` (separate counter `IaAndTabel: 10/10`, bringing total Lean 4.9.0 theorems to `84 + 10 = 94` across 8 targets).
3. Run `mix test test/ia_and_tabel_guard_test.exs` (`6/6` PASS) and `python3 scripts/verify_ia_and_tabel.py` (`V59_IA_AND_TABEL_VERIFY_PASS`).
