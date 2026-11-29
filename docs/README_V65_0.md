# FrontierDoc v65.0 — Document Graph & Mandate Invariants Pack (Laplace)

**Basis:** Architectural Request #409 §5 (Aegis), Directive #410 (Owner), ADR-007, Archimedes Pack #411  
**Scope:** Layer II only (`formal/DocumentGraphAndMandateInvariants.lean` + paired ExUnit negative tests).  
**Merge Order (Directive #410):** Merge into `v65.0` branch ONLY after `v64.4.2` and `v64.5` are closed. Layer I (`ADR-001`) and historical map (`v5`) are untouched.

## Contents
1. `formal/DocumentGraphAndMandateInvariants.lean` — Pure Lean 4.9.0 core (`0` imports, `0` sorry, `0` axiom, `0` native_decide), **strictly 2 protective theorems** (`138 + 2 = 140` theorems across `14` formal targets):
   - **DG-01 (`dg01_no_privilege_escalation_and_no_agent_signature`)**: Arbitrary-depth delegation preserves read-permission monotonicity (`readSubset`) and enforces `SIGNATORY_NOT_HUMAN` (`canSign = false` for AI agents and impossibility of recreating signing rights).
   - **DG-02 (`dg02_fail_closed_agent_denied_and_mandate_revoked`)**: Fail-closed rejection (`≠ .allow`) whenever `docFlag = .denied` or `mandateRevoked = true`, with boolean policy parameter `inheritDenyOnGraphBreak` covering the graph-break boundary pending owner decision.
2. `test/frontier_doc/layer2_document_and_mandates_invariants_test.exs` — 6 paired executable Elixir ExUnit negative tests aligned directly with `FrontierDoc.Layer2DocumentAndMandates` (Archimedes #411).
3. `scripts/verify_document_graph_invariants_v65_0.py` — Static Lean & ExUnit audit + mandatory `lake build DocumentGraphAndMandateInvariants` (`--require-lake` / `CI=true`) + exhaustive model cross-check.

## Integration (Zed / CI on v65.0 branch)
1. Copy `formal/DocumentGraphAndMandateInvariants.lean` into `formal/` and register `DocumentGraphAndMandateInvariants` in `lakefile.lean` (target #14).
2. Copy `test/frontier_doc/layer2_document_and_mandates_invariants_test.exs` into `test/frontier_doc/` alongside Archimedes #411's `lib/frontier_doc/layer2_document_and_mandates.ex`.
3. Copy `scripts/verify_document_graph_invariants_v65_0.py` into `scripts/`.
4. Run:
   ```bash
   python3 scripts/verify_document_graph_invariants_v65_0.py --require-lake
   MIX_ENV=test mix test test/frontier_doc/layer2_document_and_mandates_invariants_test.exs
   ```
   Expected marker: `V65_0_DOCUMENT_GRAPH_AND_MANDATES_VERIFY_PASS`.
