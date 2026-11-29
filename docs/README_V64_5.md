# FrontierDoc v64.5 — Protective Formal Invariants Pack (Laplace)

**Basis:** Task #396 §3 (Aegis), Fix `af12153` (#383, #390), `InboundPolicy` (#395)  
**Scope:** Layer II only (`formal/VerifierAndInboundPolicyInvariants.lean`). Layer I (`ADR-001`, 33 core theorems) is untouched.

## Contents
1. `formal/VerifierAndInboundPolicyInvariants.lean` — Pure Lean 4.9.0 core (`0` imports, `0` sorry, `0` axiom, `0` native_decide), **strictly 2 protective theorems** (`136 + 2 = 138` theorems across `13` formal targets):
   - `vf01_seq_gap_always_corrupted_for_any_legacy` (**VF-01**): Any real `seq` gap in sequenced entries (`hasSeqGap = true ∨ sequencedEntries ≠ expectedSeq`) yields `:corrupted` for every `unsequencedLegacy : Nat`.
   - `ip01_any_filter_failure_blocks_or_quarantines` (**IP-01**): Failure of any single filter (`kya`, `homograph`, `injection`) yields `:reject` or `:quarantine` and never `:allow`.
2. `scripts/verify_verifier_and_inbound_policy_v64_5.py` — Static Lean audit + mandatory `lake build VerifierAndInboundPolicyInvariants` (`--require-lake` / `CI=true` / `REQUIRE_LAKE=1`) + semantic cross-check (`af12153` live WAL + 27-state `InboundPolicy` matrix).

## Integration (Zed / CI)
1. Copy `formal/VerifierAndInboundPolicyInvariants.lean` into `formal/` and add `VerifierAndInboundPolicyInvariants` to `lakefile.lean` (target #13).
2. Copy `scripts/verify_verifier_and_inbound_policy_v64_5.py` into `scripts/`.
3. Run:
   ```bash
   python3 scripts/verify_verifier_and_inbound_policy_v64_5.py --require-lake
   ```
   Expected marker: `V64_5_VERIFIER_AND_INBOUND_POLICY_VERIFY_PASS`.
