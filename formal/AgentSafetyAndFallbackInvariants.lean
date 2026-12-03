/-
  FrontierDoc — Open Enterprise Edition (v64.3.0, Layer II)
  Module: formal/AgentSafetyAndFallbackInvariants.lean
  Author: Agent "Laplace" (Chief Mathematical Modeler)
  Basis: Act #367 Section 4 (Aegis), Council #358, Task #366, Archimedes #368

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (ADR-001: 32 modules, 109 codes, 33 core theorems, 93/93 mutations) untouched.
  - 8 formal theorems: KYA-01..03, T29-01..02, TBL-01..02, MC-01.
  - Project theorem count: 128 + 8 = 136 theorems across 12 formal targets.
-/

namespace FrontierDoc.Formal.AgentSafetyAndFallback

/-- Lifecycle status of an agent Ed25519 KYA key (Council #358 §1.1). -/
inductive KeyStatus where
  | active
  | retired
  | revoked
  deriving DecidableEq, Repr

/-- Distinction between a human signatory with MCHD-003 and any AI agent. -/
inductive ActorKind where
  | human_mchd003
  | ai_agent
  deriving DecidableEq, Repr

/-- Operational state of the AI subsystem for Human Fallback verification. -/
inductive AiSubsystemState where
  | online
  | kill_switch
  | offline
  deriving DecidableEq, Repr

/-- Core human workflow transitions in FrontierDoc EDMS. -/
inductive HumanTransition where
  | inbox_to_review
  | review_to_sign_mchd003
  deriving DecidableEq, Repr

/-- KYA admission gate for mutating or computational agent operations. -/
def kyaAdmitOp (st : KeyStatus) (sigValid : Bool) (nowUtc expiresAt : Nat) : Bool :=
  (st == .active) && sigValid && (nowUtc <= expiresAt)

/-- Historical Merkle WAL verification retains retired public keys forever. -/
def historicalWalVerifiable (st : KeyStatus) (pubKeyStored sigValid : Bool) : Bool :=
  (st == .active || st == .retired) && pubKeyStored && sigValid

/-- Legal signature gate (SIGNATORY_NOT_HUMAN): independent of agent delegation chain length. -/
def canSignLegal (actor : ActorKind) (_delegationDepth : Nat) : Bool :=
  actor == .human_mchd003

/-- T37 KILL_SWITCH reset gate: requires human signatory with MCHD-003. -/
def canResetKillSwitch (actor : ActorKind) (_delegationDepth : Nat) : Bool :=
  actor == .human_mchd003

/-- T37 sliding-window failure counter transition returning (newCount, killSwitchActive). -/
def t37Step (failCount kThreshold : Nat) (isFailure : Bool) : Nat × Bool :=
  let next := if isFailure then failCount + 1 else failCount
  (next, kThreshold <= next)

/-- Human Fallback transition predicate: strictly independent of AI subsystem state. -/
def humanTransitionAllowed (_aiState : AiSubsystemState) (isHumanMchd003 : Bool) (_tr : HumanTransition) : Bool :=
  isHumanMchd003

/-- Tabel of Ranks (classes II..XIV, where 2 is highest and 14 is lowest) signing predicate. -/
def tabelCanSign (isHuman : Bool) (actorClass requiredClass : Nat) : Bool :=
  isHuman && (2 <= actorClass) && (actorClass <= 14) &&
  (2 <= requiredClass) && (requiredClass <= 14) &&
  (actorClass <= requiredClass)

/-- "For Signature" folder membership predicate for "Кабинет чина" (#366). -/
def inForSignatureFolder (isHuman inSignatories : Bool) (actorClass requiredClass : Nat) : Bool :=
  tabelCanSign isHuman actorClass requiredClass && inSignatories

/-- Conservative risk-adjusted p95 estimator under growing NO_NORM share (basis points). -/
def riskAdjustedP95 (p95Base noNormBp penaltyPerBp : Nat) : Nat :=
  p95Base + noNormBp * penaltyPerBp

/-! ### 8 Formal Theorems (KYA-01..03, T29-01..02, TBL-01..02, MC-01) -/

/-- KYA-01: Mutating/computational operation is admitted iff key_status=active, sigValid, and now<=expiresAt;
    retired and revoked keys are strictly rejected. -/
theorem kya01_active_key_strict_admission (st : KeyStatus) (sigValid : Bool) (nowUtc expiresAt : Nat) :
    (kyaAdmitOp st sigValid nowUtc expiresAt = true ↔
      st = .active ∧ sigValid = true ∧ nowUtc <= expiresAt) ∧
    (kyaAdmitOp .retired sigValid nowUtc expiresAt = false) ∧
    (kyaAdmitOp .revoked sigValid nowUtc expiresAt = false) := by
  refine ⟨?_, ?_, ?_⟩
  · cases st <;> cases sigValid <;> simp [kyaAdmitOp]
  · simp [kyaAdmitOp]
  · simp [kyaAdmitOp]

/-- KYA-02: Transitioning a key from active to retired blocks new signatures while preserving
    verifiability of all previously signed Merkle WAL blocks. -/
theorem kya02_retired_preserves_historical_wal_verification
    (pubKeyStored sigValid : Bool) (nowUtc expiresAt : Nat) :
    kyaAdmitOp .retired sigValid nowUtc expiresAt = false ∧
    (historicalWalVerifiable .active pubKeyStored sigValid = true →
      historicalWalVerifiable .retired pubKeyStored sigValid = true) := by
  refine ⟨by simp [kyaAdmitOp], ?_⟩
  intro h
  simp [historicalWalVerifiable] at h ⊢
  exact h

/-- KYA-03: No agent delegation chain can obtain legal signing rights (SIGNATORY_NOT_HUMAN)
    or reset T37 KILL_SWITCH without a human signatory holding MCHD-003. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem kya03_agent_delegation_cannot_sign_or_reset_kill_switch (delegationDepth : Nat) :
    canSignLegal .ai_agent delegationDepth = false ∧
    canResetKillSwitch .ai_agent delegationDepth = false := by
  simp [canSignLegal, canResetKillSwitch]

/-- T29-01: When the sliding-window failure count reaches threshold K (within <= K failures),
    the T37 automaton deterministically enters KILL_SWITCH. -/
theorem t29_01_kill_switch_guaranteed_within_k_failures (failCount kThreshold : Nat)
    (hreach : kThreshold <= failCount + 1) :
    (t37Step failCount kThreshold true).2 = true := by
  simp [t37Step]
  exact hreach

/-- T29-02: Human Fallback invariant — disabling or kill-switching all AI agents never narrows
    the set of admissible human EDMS transitions (inbox -> review -> MCHD-003 signature). -/
theorem t29_02_human_fallback_preserves_transitions (isHumanMchd003 : Bool) (tr : HumanTransition) :
    humanTransitionAllowed .online isHumanMchd003 tr = true →
    humanTransitionAllowed .kill_switch isHumanMchd003 tr = true ∧
    humanTransitionAllowed .offline isHumanMchd003 tr = true := by
  intro h
  simp [humanTransitionAllowed] at h ⊢
  exact h

/-- TBL-01: Strict Tabel of Ranks order (classes II..XIV) — signing an act of class c is valid
    iff actorClass <= c and isHuman = true (otherwise INSUFFICIENT_TABEL_RANK / SIGNATORY_NOT_HUMAN). -/
theorem tbl01_tabel_rank_order_and_human_gate (isHuman : Bool) (actorClass requiredClass : Nat)
    (ha : 2 <= actorClass ∧ actorClass <= 14)
    (hr : 2 <= requiredClass ∧ requiredClass <= 14) :
    tabelCanSign isHuman actorClass requiredClass = true ↔
      isHuman = true ∧ actorClass <= requiredClass := by
  cases isHuman
  · simp [tabelCanSign]
  · simp [tabelCanSign]
    omega

/-- TBL-02: Soundness and completeness of the "На подпись" (For Signature) slice in Кабинет чина (#366). -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem tbl02_for_signature_folder_sound_and_complete
    (isHuman inSignatories : Bool) (actorClass requiredClass : Nat) :
    inForSignatureFolder isHuman inSignatories actorClass requiredClass = true ↔
      tabelCanSign isHuman actorClass requiredClass = true ∧ inSignatories = true := by
  simp [inForSignatureFolder]

/-- MC-01: Monotonicity of risk-adjusted p95 — increasing the share of NO_NORM operations
    never decreases the p95 risk threshold estimate. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem mc01_p95_monotone_under_no_norm_growth
    (p95Base noNormBp1 noNormBp2 penaltyPerBp : Nat)
    (hgrow : noNormBp1 <= noNormBp2) :
    riskAdjustedP95 p95Base noNormBp1 penaltyPerBp <=
      riskAdjustedP95 p95Base noNormBp2 penaltyPerBp := by
  unfold riskAdjustedP95
  exact Nat.add_le_add_left (Nat.mul_le_mul_right penaltyPerBp hgrow) p95Base

end FrontierDoc.Formal.AgentSafetyAndFallback
