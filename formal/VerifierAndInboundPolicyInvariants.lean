/-
  FrontierDoc — Open Enterprise Edition (v64.5, Layer II)
  Module: formal/VerifierAndInboundPolicyInvariants.lean
  Author: Agent "Laplace" (Chief Mathematical Modeler)
  Basis: Task #396 §3 (Aegis), Fix af12153 (#383, #390), InboundPolicy (#395)

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (ADR-001: 32 modules, 109 codes, 33 core theorems, 93/93 mutations) untouched.
  - Strictly 2 targeted protective theorems (no bloat):
      1. VF-01: Verifier seq-gap invariant after fix af12153.
      2. IP-01: InboundPolicy fail-closed invariant (KYA + HomographGuard + Injection).
  - Project theorem count: 136 + 2 = 138 theorems across 13 formal targets.
-/

namespace FrontierDoc.Formal.VerifierAndInboundPolicy

/-- Verdict returned by `FrontierDoc.AuditChain.Verifier` after fix `af12153`. -/
inductive VerifierVerdict where
  | ok
  | degraded_legacy
  | corrupted
  deriving DecidableEq, Repr

/-- Number of sequenced entries after subtracting strictly unsequenced `:legacy` records
    (`seq == nil and chain_fields == :legacy`), mirroring commit `af12153`. -/
def sequencedCount (totalEntries unsequencedLegacy : Nat) : Nat :=
  totalEntries - unsequencedLegacy

/-- Abstracted decision rule of `AuditChain.Verifier` after fix `af12153`:
    any detected `seq` gap or completeness mismatch in sequenced entries yields `:corrupted`;
    otherwise any legacy presence yields `:degraded_legacy`; otherwise `:ok`. -/
def verifyChain (totalEntries unsequencedLegacy expectedSeq : Nat)
    (hasSeqGap hasLegacyEntries : Bool) : VerifierVerdict :=
  if hasSeqGap = true ∨ sequencedCount totalEntries unsequencedLegacy ≠ expectedSeq then
    .corrupted
  else if hasLegacyEntries = true ∨ unsequencedLegacy > 0 then
    .degraded_legacy
  else
    .ok

/-- Individual filter outcome inside `InboundPolicy` (KYA, HomographGuard, Injection). -/
inductive FilterResult where
  | pass
  | reject
  | quarantine
  deriving DecidableEq, Repr

/-- Aggregate decision of `InboundPolicy` facade over KYA + `AiFirewall`. -/
inductive PolicyDecision where
  | allow
  | reject
  | quarantine
  deriving DecidableEq, Repr

/-- Fail-closed composition for `InboundPolicy`:
    any `reject` blocks; otherwise any `quarantine` quarantines; only all-`pass` allows. -/
def evaluateInboundPolicy (kya homograph injection : FilterResult) : PolicyDecision :=
  match kya, homograph, injection with
  | .reject, _, _ => .reject
  | _, .reject, _ => .reject
  | _, _, .reject => .reject
  | .quarantine, _, _ => .quarantine
  | _, .quarantine, _ => .quarantine
  | _, _, .quarantine => .quarantine
  | .pass, .pass, .pass => .allow

/-! ### 2 Protective Theorems (VF-01, IP-01) -/

/-- VF-01 (Verifier invariant after `af12153`):
    Any real `seq` gap among sequenced entries (`hasSeqGap = true` or `sequencedEntries ≠ expectedSeq`)
    always produces `:corrupted`, regardless of the number of unsequenced `:legacy` records. -/
theorem vf01_seq_gap_always_corrupted_for_any_legacy
    (sequencedEntries unsequencedLegacy expectedSeq : Nat)
    (hasSeqGap hasLegacyEntries : Bool)
    (hgap : hasSeqGap = true ∨ sequencedEntries ≠ expectedSeq) :
    verifyChain (sequencedEntries + unsequencedLegacy) unsequencedLegacy expectedSeq
      hasSeqGap hasLegacyEntries = .corrupted := by
  simp only [verifyChain, sequencedCount, Nat.add_sub_cancel]
  exact if_pos hgap

/-- IP-01 (InboundPolicy fail-closed property):
    Failure (non-pass) of any single inbound filter — KYA (`AgentAuthPlug`),
    `HomographGuard` (`FW-I01..I03`), or Injection barrier — always yields
    `:reject` or `:quarantine` and never `:allow`. -/
theorem ip01_any_filter_failure_blocks_or_quarantines
    (kya homograph injection : FilterResult)
    (hfail : kya ≠ .pass ∨ homograph ≠ .pass ∨ injection ≠ .pass) :
    (evaluateInboundPolicy kya homograph injection = .reject ∨
      evaluateInboundPolicy kya homograph injection = .quarantine) ∧
    evaluateInboundPolicy kya homograph injection ≠ .allow := by
  cases kya <;> cases homograph <;> cases injection <;>
    simp_all [evaluateInboundPolicy]

end FrontierDoc.Formal.VerifierAndInboundPolicy
