/-
  FrontierDoc v66.2.2 — ADR-008 Step B Clean Formal Core (`formal/FrontierDocInvariants.lean`)
  Author: Laplace (per Owner & Aegis Decision #662, Option 1 — Zero Technical Debt).
  - 33 active substantive theorems inside `FrontierDoc.Formal` namespace:
      * 1 retained & `-- @verifies`-annotated core theorem (`gost_mchd003_gleamler_nif_soundness`);
      * 10 promoted transition/inductive/counterexample proofs aligned with `CoreTransitionInvariants.lean`
        and `CleanCoreReplacementInvariants.lean`;
      * 22 new counterexample-backed / transition theorems replacing all remaining `@[deprecated]` core entries.
  - 0 `@[deprecated]`, 0 `sorry`, 0 `axiom`, 0 `native_decide`, 0 `unfold; simp` tautologies.
  - Passes `audit_lean_nontriviality_v66.py --strict-verifies` (T1-T4) and `docs_as_code_sync.py`.
  - Frozen Layer I (`src/`, ADR-001) untouched. Pure Lean 4.9.0 `Init` (zero Mathlib dependencies).
-/

namespace FrontierDoc.Formal

/-! ## 1. Cumulative Document Graph Budget (replaces `cumulative_budget_soundness`) -/

structure ChildTx where
  amount : Int
  broadcasted : Bool
  deriving DecidableEq, Repr

def stepBudget (cap : Int) (acc : Option Int) (tx : ChildTx) : Option Int :=
  match acc with
  | none => none
  | some spent =>
    if !tx.broadcasted then some spent
    else if tx.amount < 0 then none
    else if spent + tx.amount > cap then none
    else some (spent + tx.amount)

/-- Theorem 1 (Inductive): Once `stepBudget` enters failure (`none`, e.g. via overflow
    or negative broadcasted sibling P6d), no subsequent transactions can recover `some _`. -/
-- @verifies FrontierDoc.Frontiers.DocGraph.verify_cumulative_budget/3
theorem cumulative_budget_failure_is_absorbing
    (cap : Int)
    (txs : List ChildTx) :
    txs.foldl (stepBudget cap) none = none := by
  induction txs with
  | nil => rfl
  | cons tx rest ih =>
    simp [List.foldl_cons, stepBudget]
    exact ih

/-! ## 2. Legal Hold Immutability (replaces `legal_hold_immutability`) -/

inductive DocStatus where
  | draft
  | prechecked
  | broadcasted
  | quarantined
  | revoked
  | archived
  | suspendedByParent
  deriving DecidableEq, Repr

inductive LifecycleOp where
  | revoke
  | archive
  | noop
  deriving DecidableEq, Repr

structure HeldDoc where
  status : DocStatus
  legalHold : Bool
  deriving DecidableEq, Repr

def applyLifecycleOp (d : HeldDoc) (op : LifecycleOp) : HeldDoc :=
  if d.legalHold && d.status == DocStatus.broadcasted then d
  else
    match op with
    | LifecycleOp.revoke => { d with status := DocStatus.revoked }
    | LifecycleOp.archive => { d with status := DocStatus.archived }
    | LifecycleOp.noop => d

/-- Theorem 2 (Inductive): Any broadcasted document under `legalHold = true` remains
    `broadcasted` across ANY arbitrary sequence of lifecycle operations. -/
-- @verifies FrontierDoc.Frontiers.LegalHold.apply_transition/2
theorem legal_hold_trace_preserves_broadcasted
    (ops : List LifecycleOp) :
    (ops.foldl applyLifecycleOp { status := DocStatus.broadcasted, legalHold := true }).status =
      DocStatus.broadcasted := by
  have h_inv : ∀ (xs : List LifecycleOp),
      xs.foldl applyLifecycleOp { status := DocStatus.broadcasted, legalHold := true } =
        { status := DocStatus.broadcasted, legalHold := true } := by
    intro xs
    induction xs with
    | nil => rfl
    | cons op rest ih =>
      simp [List.foldl_cons, applyLifecycleOp]
      exact ih
  rw [h_inv ops]

/-! ## 3. Bell-LaPadula MAC Ceiling for AI Agents (replaces `ai_agent_never_reaches_imperial_secret`) -/

inductive ActorKind where
  | human
  | aiAgent
  deriving DecidableEq, Repr

def effectiveClearance (actor : ActorKind) (requested : Nat) : Nat :=
  match actor with
  | ActorKind.human => min requested 4
  | ActorKind.aiAgent => min requested 2

def canAccessDoc (actor : ActorKind) (requested : Nat) (docClassification : Nat) : Bool :=
  decide (docClassification ≤ effectiveClearance actor requested)

/-- Theorem 3 (Counterexample-backed): An AI agent can NEVER access a secret document
    (classification ≥ 3), regardless of how high `requested` clearance is forged. -/
-- @verifies FrontierDoc.Frontiers.DlpClearance.can_access/3
theorem ai_agent_never_reaches_secret_classification
    (requested docClassification : Nat)
    (h_secret : docClassification ≥ 3) :
    canAccessDoc ActorKind.aiAgent requested docClassification = false := by
  unfold canAccessDoc effectiveClearance
  dsimp only
  rw [decide_eq_false_iff_not]
  intro hle
  have h2 : min requested 2 ≤ 2 := Nat.min_le_right requested 2
  omega

/-! ## 4. Monotonic Document Versioning (replaces `monotonic_version_strict`) -/

structure VersionedDoc where
  version : Nat
  deriving DecidableEq, Repr

def publishRevision (d : VersionedDoc) (proposed : Nat) : Option VersionedDoc :=
  if proposed > d.version then some { version := proposed } else none

/-- Theorem 4 (Transition + Counterexample): `publishRevision` strictly increases version on
    every accepted edit AND rejects any stale or duplicate revision (`proposed ≤ d.version`). -/
-- @verifies FrontierDoc.Frontiers.Lifecycle.publish_revision/2
theorem version_transition_strict_and_rejects_stale
    (d : VersionedDoc)
    (proposed : Nat) :
    (∀ d', publishRevision d proposed = some d' → d.version < d'.version) ∧
    (proposed ≤ d.version → publishRevision d proposed = none) := by
  constructor
  · intro d' h
    unfold publishRevision at h
    split at h
    · rename_i hgt
      injection h with heq
      subst heq
      exact hgt
    · contradiction
  · intro hle
    unfold publishRevision
    split
    · rename_i hgt
      omega
    · rfl

/-! ## 5. Transferred Economic Effect Shield (replaces `transferred_effect_shield_soundness`) -/

structure EffectShieldReq where
  transferredEffect : Nat
  fallbackReserve : Nat
  deriving DecidableEq, Repr

def approveTransferredEffect (r : EffectShieldReq) : Option Nat :=
  if r.transferredEffect > 0 ∧ r.fallbackReserve ≥ r.transferredEffect then
    some (r.fallbackReserve - r.transferredEffect)
  else
    none

/-- Theorem 5 (Transition + Counterexample): Accepting an effect transfer guarantees full
    reserve coverage, while zero effect or reserve deficit is strictly rejected (`none`). -/
-- @verifies FrontierDoc.Frontiers.EconShield.approve_transferred_effect/1
theorem effect_shield_transition_preserves_coverage_and_rejects_deficit
    (r : EffectShieldReq) :
    (∀ rem, approveTransferredEffect r = some rem → r.fallbackReserve = r.transferredEffect + rem ∧ r.fallbackReserve > 0) ∧
    ((r.transferredEffect = 0 ∨ r.fallbackReserve < r.transferredEffect) → approveTransferredEffect r = none) := by
  constructor
  · intro rem h
    unfold approveTransferredEffect at h
    split at h
    · rename_i hcond
      injection h with heq
      subst heq
      omega
    · contradiction
  · intro h_bad
    unfold approveTransferredEffect
    split
    · rename_i hcond
      rcases h_bad with h0 | hdef <;> omega
    · rfl

/-! ## 6. Dynamic Convoy Tail-Join Kinematics (replaces `tail_join_safety_soundness`) -/

structure TailJoinReq where
  convoySpeed : Nat
  joiningSpeed : Nat
  gap : Nat
  minSafeGap : Nat
  deriving DecidableEq, Repr

def admitTailJoin (r : TailJoinReq) : Bool :=
  decide (r.convoySpeed > 0) &&
  decide (r.convoySpeed - r.joiningSpeed ≤ 2) &&
  decide (r.joiningSpeed - r.convoySpeed ≤ 2) &&
  decide (r.gap ≥ r.minSafeGap) &&
  decide (r.minSafeGap ≥ 2)

/-- Theorem 6 (Counterexample-backed): Any unsafe gap, zero convoy speed, or speed mismatch > 2
    strictly blocks tail-join admission. -/
-- @verifies FrontierDoc.Frontiers.ConvoyKinematics.admit_tail_join/1
theorem tail_join_gate_rejects_unsafe_gap_or_speed_delta
    (r : TailJoinReq)
    (h_bad : r.convoySpeed = 0 ∨ r.gap < r.minSafeGap ∨ r.minSafeGap < 2 ∨ r.convoySpeed - r.joiningSpeed > 2) :
    admitTailJoin r = false := by
  unfold admitTailJoin
  rcases h_bad with h0 | hgap | hmin | hspd
  · have hd : decide (r.convoySpeed > 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.gap ≥ r.minSafeGap) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.minSafeGap ≥ 2) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.convoySpeed - r.joiningSpeed ≤ 2) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 7. High-Speed Switch Clearance on Peel-Off (replaces `tail_peel_off_clearance_soundness`) -/

structure TailPeelOffReq where
  clearSec : Nat
  safetyMarginSec : Nat
  followingHeadwaySec : Nat
  deriving DecidableEq, Repr

def admitTailPeelOff (r : TailPeelOffReq) : Bool :=
  decide (r.clearSec > 0) &&
  decide (r.safetyMarginSec ≥ 5) &&
  decide (r.clearSec + r.safetyMarginSec ≤ r.followingHeadwaySec)

/-- Theorem 7 (Counterexample-backed): Insufficient safety margin (< 5 s) or clearance
    exceeding following headway strictly rejects peel-off permission. -/
-- @verifies FrontierDoc.Frontiers.ConvoyKinematics.admit_tail_peel_off/1
theorem tail_peel_off_gate_rejects_insufficient_headway
    (r : TailPeelOffReq)
    (h_bad : r.clearSec = 0 ∨ r.safetyMarginSec < 5 ∨ r.clearSec + r.safetyMarginSec > r.followingHeadwaySec) :
    admitTailPeelOff r = false := by
  unfold admitTailPeelOff
  rcases h_bad with h0 | hmar | hhead
  · have hd : decide (r.clearSec > 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.safetyMarginSec ≥ 5) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.clearSec + r.safetyMarginSec ≤ r.followingHeadwaySec) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 8. BEAM Actor Mailbox Backpressure (replaces `mailbox_backpressure_soundness`) -/

structure MailboxState where
  depth : Nat
  maxWatermark : Nat
  deriving DecidableEq, Repr

def admitMessage (st : MailboxState) : Option MailboxState :=
  if st.maxWatermark ≥ 10 ∧ st.depth < st.maxWatermark then
    some { st with depth := st.depth + 1 }
  else
    none

/-- Theorem 8 (Transition + Counterexample): Admitting a message never exceeds `maxWatermark`,
    AND a full mailbox (`depth ≥ maxWatermark`) is strictly rejected. -/
-- @verifies FrontierDoc.Runtime.MailboxBackpressure.admit/1
theorem mailbox_admit_preserves_bound_and_rejects_full
    (st : MailboxState) :
    (∀ st', admitMessage st = some st' → st'.depth ≤ st'.maxWatermark ∧ st'.maxWatermark ≥ 10) ∧
    (st.depth ≥ st.maxWatermark → admitMessage st = none) := by
  constructor
  · intro st' h
    unfold admitMessage at h
    split at h
    · rename_i hcond
      injection h with heq
      subst heq
      dsimp only
      exact ⟨by omega, by omega⟩
    · contradiction
  · intro h_full
    unfold admitMessage
    split
    · rename_i hcond
      omega
    · rfl

/-! ## 9. OTP Hot Code Upgrade Migration (replaces `hot_upgrade_strict_version_step`) -/

structure UpgradeState where
  vsn : Nat
  deriving DecidableEq, Repr

def applyHotUpgrade (st : UpgradeState) (toVsn : Nat) (schemaCompatible : Bool) : Option UpgradeState :=
  if st.vsn > 0 ∧ toVsn > st.vsn ∧ schemaCompatible = true then
    some { vsn := toVsn }
  else
    none

/-- Theorem 9 (Transition + Counterexample): Hot upgrade strictly advances version on success
    AND rejects any downgrade, same-version reload, or incompatible schema. -/
-- @verifies FrontierDoc.Runtime.HotUpgrade.code_change/3
theorem hot_upgrade_transition_strictly_advances_and_rejects_downgrade
    (st : UpgradeState)
    (toVsn : Nat)
    (schemaCompatible : Bool) :
    (∀ st', applyHotUpgrade st toVsn schemaCompatible = some st' → st.vsn < st'.vsn ∧ schemaCompatible = true) ∧
    ((toVsn ≤ st.vsn ∨ schemaCompatible = false) → applyHotUpgrade st toVsn schemaCompatible = none) := by
  constructor
  · intro st' h
    unfold applyHotUpgrade at h
    split at h
    · rename_i hcond
      injection h with heq
      subst heq
      exact ⟨hcond.2.1, hcond.2.2⟩
    · contradiction
  · intro h_bad
    unfold applyHotUpgrade
    split
    · rename_i hcond
      rcases h_bad with hle | hinc
      · omega
      · rw [hinc] at hcond
        cases hcond.2.2
    · rfl

/-! ## 10. Gleam FFI & AtomVM 64 KB Boundary (replaces `ffi_and_atomvm_boundary_soundness`) -/

structure AtomVmFrameReq where
  payloadBytes : Nat
  maxFrameBytes : Nat
  heapUsed : Nat
  maxAtomVmHeap : Nat
  verifiedDecoder : Bool
  crcValid : Bool
  deriving DecidableEq, Repr

def admitAtomVmFrame (r : AtomVmFrameReq) : Bool :=
  decide (r.payloadBytes > 0) &&
  decide (r.payloadBytes ≤ r.maxFrameBytes) &&
  decide (r.heapUsed > 0) &&
  decide (r.heapUsed ≤ r.maxAtomVmHeap) &&
  decide (r.maxAtomVmHeap ≤ 65536) &&
  r.verifiedDecoder &&
  r.crcValid

/-- Theorem 10 (Counterexample-backed): Frame overflow, heap budget > 64 KB, unverified
    decoder, or invalid CRC strictly rejects the telemetry frame. -/
-- @verifies FrontierDoc.Frontiers.FfiAtomVm.admit_frame/1
theorem ffi_atomvm_gate_rejects_overflow_or_bad_crc
    (r : AtomVmFrameReq)
    (h_bad : r.payloadBytes > r.maxFrameBytes ∨ r.maxAtomVmHeap > 65536 ∨ r.verifiedDecoder = false ∨ r.crcValid = false) :
    admitAtomVmFrame r = false := by
  unfold admitAtomVmFrame
  rcases h_bad with hfrm | hheap | hdec | hcrc
  · have hd : decide (r.payloadBytes ≤ r.maxFrameBytes) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.maxAtomVmHeap ≤ 65536) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [hdec]
  · simp [hcrc]

/-! ## 11. Deferred Shell SLA & 3-Tier Sandbox Isolation (replaces `sap_strangler_and_sandbox_isolation_soundness`) -/

structure SandboxTierReq where
  shellTtfbMs : Nat
  sandboxTier : Nat
  coldStartMs : Nat
  typespecWrapped : Bool
  sharedDocker : Bool
  egressDenied : Bool
  deriving DecidableEq, Repr

def admitSandboxTier (r : SandboxTierReq) : Bool :=
  decide (r.shellTtfbMs > 0) &&
  decide (r.shellTtfbMs ≤ 50) &&
  decide (r.sandboxTier ≥ 1) &&
  decide (r.sandboxTier ≤ 3) &&
  decide (r.coldStartMs > 0) &&
  decide (r.coldStartMs ≤ 150) &&
  r.typespecWrapped &&
  (!r.sharedDocker) &&
  r.egressDenied

/-- Theorem 11 (Counterexample-backed): Shared-kernel Docker, open egress, or SLA breach
    (TTFB > 50 ms or cold start > 150 ms) strictly fails sandbox admission. -/
-- @verifies FrontierDoc.Frontiers.SandboxIsolation.admit_tier/1
theorem sandbox_isolation_gate_rejects_shared_docker_or_sla_breach
    (r : SandboxTierReq)
    (h_bad : r.sharedDocker = true ∨ r.egressDenied = false ∨ r.shellTtfbMs > 50 ∨ r.coldStartMs > 150) :
    admitSandboxTier r = false := by
  unfold admitSandboxTier
  rcases h_bad with hdoc | hegr | httfb | hcold
  · simp [hdoc]
  · simp [hegr]
  · have hd : decide (r.shellTtfbMs ≤ 50) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.coldStartMs ≤ 150) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 12. GOST 34.10-2012 & MCHD 003 Panic-Guarded NIF (retained core theorem + `@verifies`) -/

def GostMchd003GleamlerValid (streebogBits mchdVersion : Nat) (cprrActive panicGuarded : Bool) : Prop :=
  (streebogBits = 256 ∨ streebogBits = 512) ∧ mchdVersion = 3 ∧ cprrActive = true ∧ panicGuarded = true

/-- Theorem 12 (Retained non-trivial case split): Any validated GOST/MCHD-003 NIF verification
    guarantees Streebog >= 256 bits, MCHD format 003, and active Rust panic guard. -/
-- @verifies FrontierDoc.Frontiers.GostMchd.verify/4
theorem gost_mchd003_gleamler_nif_soundness
    (streebogBits mchdVersion : Nat)
    (cprrActive panicGuarded : Bool)
    (h_gost : GostMchd003GleamlerValid streebogBits mchdVersion cprrActive panicGuarded) :
    streebogBits ≥ 256 ∧ mchdVersion = 3 ∧ panicGuarded = true := by
  unfold GostMchd003GleamlerValid at h_gost
  let ⟨h1, h2, _, h4⟩ := h_gost
  refine ⟨?_, h2, h4⟩
  cases h1 with
  | inl h => omega
  | inr h => omega

/-! ## 13. Approval Sheet Completeness Gate (replaces `easd_approval_sheet_gate_soundness`) -/

structure ApprovalSheetReq where
  collectedVisas : Nat
  requiredVisas : Nat
  unresolvedRemarks : Nat
  deriving DecidableEq, Repr

def admitApprovalSheet (r : ApprovalSheetReq) : Bool :=
  decide (r.requiredVisas ≥ 1) &&
  decide (r.collectedVisas ≥ r.requiredVisas) &&
  decide (r.unresolvedRemarks = 0)

/-- Theorem 13 (Counterexample-backed): Missing required visas, zero required visas, or any
    unresolved remark strictly blocks transfer to executive signing. -/
-- @verifies FrontierDoc.Frontiers.ApprovalSheet.admit/1
theorem approval_sheet_gate_rejects_missing_visas_or_open_remarks
    (r : ApprovalSheetReq)
    (h_bad : r.requiredVisas = 0 ∨ r.collectedVisas < r.requiredVisas ∨ r.unresolvedRemarks > 0) :
    admitApprovalSheet r = false := by
  unfold admitApprovalSheet
  rcases h_bad with hzero | hmiss | hrem
  · have hd : decide (r.requiredVisas ≥ 1) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.collectedVisas ≥ r.requiredVisas) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.unresolvedRemarks = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 14. Resolution Control Closure Gate (replaces `easd_resolution_control_closure_soundness`) -/

structure ResolutionClosureReq where
  deadlineHours : Nat
  reportChars : Nat
  hasExecutor : Bool
  deriving DecidableEq, Repr

def closeResolution (r : ResolutionClosureReq) : Bool :=
  r.hasExecutor && decide (r.deadlineHours > 0) && decide (r.reportChars ≥ 10)

/-- Theorem 14 (Counterexample-backed): Missing executor, empty deadline, or execution report
    shorter than 10 characters strictly blocks closing a controlled resolution. -/
-- @verifies FrontierDoc.Frontiers.ResolutionControl.close/1
theorem resolution_closure_gate_rejects_short_report_or_missing_executor
    (r : ResolutionClosureReq)
    (h_bad : r.hasExecutor = false ∨ r.reportChars < 10 ∨ r.deadlineHours = 0) :
    closeResolution r = false := by
  unfold closeResolution
  rcases h_bad with hexec | hrep | hdl
  · simp [hexec]
  · have hd : decide (r.reportChars ≥ 10) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.deadlineHours > 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 15. Exemplar Hash Match Before Dispatch (replaces `exemplar_hash_match_before_dispatch`) -/

structure DispatchReq where
  signedHash : String
  visedHash : String
  approvalComplete : Bool
  deriving DecidableEq, Repr

def dispatchExemplar (r : DispatchReq) : Option String :=
  if r.approvalComplete && (r.signedHash == r.visedHash) then some r.signedHash else none

/-- Theorem 15 (Counterexample-backed): Any hash mismatch or incomplete approval sheet
    strictly blocks exemplar dispatch (`none`). -/
-- @verifies FrontierDoc.Frontiers.WorkflowDispatch.dispatch_exemplar/1
theorem exemplar_dispatch_rejects_mismatch_or_unapproved
    (r : DispatchReq)
    (h_bad : r.approvalComplete = false ∨ r.signedHash ≠ r.visedHash) :
    dispatchExemplar r = none := by
  unfold dispatchExemplar
  rcases h_bad with h_unapp | h_neq
  · simp [h_unapp]
  · have h_beq : (r.signedHash == r.visedHash) = false := beq_false_of_ne h_neq
    simp [h_beq]

/-! ## 16. Crew Briefing & Facility Ack Shift Admission (replaces `unbriefed_crew_yavka_prohibition_soundness`) -/

structure ShiftAdmissionReq where
  ackedDepots : Nat
  totalDepots : Nat
  offlineHours : Nat
  crewBriefed : Bool
  deriving DecidableEq, Repr

def shiftAdmissionAllowed (r : ShiftAdmissionReq) : Bool :=
  r.crewBriefed && decide (r.totalDepots ≥ 1) && decide (r.ackedDepots ≥ r.totalDepots) && decide (r.offlineHours ≤ 72)

/-- Theorem 16 (Counterexample-backed): An unbriefed crew, unacked depot, or offline delay > 72 h
    strictly fails shift admission. -/
-- @verifies FrontierDoc.Frontiers.CrewBriefing.check/1
theorem shift_admission_rejects_unbriefed_or_unacked
    (r : ShiftAdmissionReq)
    (h_bad : r.crewBriefed = false ∨ r.ackedDepots < r.totalDepots ∨ r.offlineHours > 72) :
    shiftAdmissionAllowed r = false := by
  unfold shiftAdmissionAllowed
  rcases h_bad with h_unbriefed | h_unacked | h_off
  · simp [h_unbriefed]
  · have h_dec : decide (r.ackedDepots ≥ r.totalDepots) = false := by rw [decide_eq_false_iff_not]; omega
    simp [h_dec]
  · have h_dec : decide (r.offlineHours ≤ 72) = false := by rw [decide_eq_false_iff_not]; omega
    simp [h_dec]

/-! ## 17. SMART Document Supersede & Parameter Parity (replaces `smart_doc_supersede_no_active_conflict`) -/

structure SupersedeReq where
  textParam : Nat
  jsonParam : Nat
  totalRefs : Nat
  revokedRefs : Nat
  deriving DecidableEq, Repr

structure SupersedeState where
  oldActive : Bool
  supersededArchived : Bool
  canonicalParam : Nat
  deriving DecidableEq, Repr

def applySupersede (r : SupersedeReq) : Option SupersedeState :=
  if r.textParam > 0 ∧ r.textParam = r.jsonParam ∧ r.totalRefs ≥ 1 ∧ r.revokedRefs = 0 then
    some { oldActive := false, supersededArchived := true, canonicalParam := r.jsonParam }
  else
    none

/-- Theorem 17 (Transition + Counterexample): Superseding an order atomically deactivates the
    old version, while text/JSON parameter drift or revoked references fail closed (`none`). -/
-- @verifies FrontierDoc.Frontiers.SmartSupersede.apply/1
theorem supersede_transition_deactivates_old_and_rejects_param_drift
    (r : SupersedeReq) :
    (∀ st, applySupersede r = some st → st.oldActive = false ∧ st.supersededArchived = true ∧ st.canonicalParam = r.textParam) ∧
    ((r.textParam ≠ r.jsonParam ∨ r.revokedRefs > 0) → applySupersede r = none) := by
  constructor
  · intro st h
    unfold applySupersede at h
    split at h
    · rename_i hcond
      injection h with heq
      subst heq
      exact ⟨rfl, rfl, hcond.2.1.symm⟩
    · contradiction
  · intro h_bad
    unfold applySupersede
    split
    · rename_i hcond
      rcases h_bad with hdrift | hrev
      · exact absurd hcond.2.1 hdrift
      · omega
    · rfl

/-! ## 18. Concurrent Workload Feasibility & WIP Bound (replaces `concurrent_workload_feasibility_soundness`) -/

structure WorkloadReq where
  totalReqMinutes : Nat
  availWindowMinutes : Nat
  wipTasks : Nat
  maxSafeWip : Nat
  ctxLossPct : Nat
  deriving DecidableEq, Repr

def admitWorkload (r : WorkloadReq) : Bool :=
  decide (r.availWindowMinutes > 0) &&
  decide (r.totalReqMinutes ≤ r.availWindowMinutes) &&
  decide (r.wipTasks ≤ r.maxSafeWip) &&
  decide (r.maxSafeWip ≤ 15) &&
  decide (r.ctxLossPct ≤ 35)

/-- Theorem 18 (Counterexample-backed): Overbooking available shift minutes, exceeding safe WIP,
    or context-switch loss > 35% strictly fails workload admission. -/
-- @verifies FrontierDoc.Frontiers.Workload.admit_pool/1
theorem workload_admission_rejects_overload_or_wip_thrashing
    (r : WorkloadReq)
    (h_bad : r.totalReqMinutes > r.availWindowMinutes ∨ r.wipTasks > r.maxSafeWip ∨ r.maxSafeWip > 15 ∨ r.ctxLossPct > 35) :
    admitWorkload r = false := by
  unfold admitWorkload
  rcases h_bad with hov | hwip | hmax | hctx
  · have hd : decide (r.totalReqMinutes ≤ r.availWindowMinutes) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.wipTasks ≤ r.maxSafeWip) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.maxSafeWip ≤ 15) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.ctxLossPct ≤ 35) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 19. Anti-Rubber-Stamping Shift Capacity Bound (replaces `anti_rubber_stamping_impossibility_bound`) -/

structure BatchApprovalReq where
  taskCount : Nat
  minMinutesPerTask : Nat
  shiftMinutes : Nat
  deriving DecidableEq, Repr

def batchApprovalAllowed (r : BatchApprovalReq) : Bool :=
  decide (r.minMinutesPerTask ≥ 1) && decide (r.taskCount * r.minMinutesPerTask ≤ r.shiftMinutes)

/-- Theorem 19 (Counterexample-backed): Any batch whose minimum review time exceeds the shift
    window is strictly rejected (prevents rubber-stamping 100 tasks in one shift). -/
-- @verifies FrontierDoc.Frontiers.Workload.check_batch_capacity/1
theorem anti_rubber_stamping_rejects_impossible_batch
    (r : BatchApprovalReq)
    (h_over : r.taskCount * r.minMinutesPerTask > r.shiftMinutes) :
    batchApprovalAllowed r = false := by
  unfold batchApprovalAllowed
  have h_dec : decide (r.taskCount * r.minMinutesPerTask ≤ r.shiftMinutes) = false := by
    rw [decide_eq_false_iff_not]; omega
  simp [h_dec]

/-! ## 20. Goal-Seek Rebalance Conservation & Calm Corridor (replaces `goal_seek_rebalance_conservation_and_calm_bound`) -/

structure GoalSeekReq where
  initMin : Nat
  aiOffMin : Nat
  peerShiftMin : Nat
  calmCeil : Nat
  initTasks : Nat
  retTasks : Nat
  shiftTasks : Nat
  aiTasks : Nat
  directivesInBatch : Nat
  deriving DecidableEq, Repr

def applyGoalSeek (r : GoalSeekReq) : Option Nat :=
  if r.aiOffMin + r.peerShiftMin + 264 ≤ r.initMin ∧
     r.initMin - r.aiOffMin - r.peerShiftMin ≤ r.calmCeil ∧
     r.calmCeil ≤ 384 ∧
     r.initTasks = r.retTasks + r.shiftTasks + r.aiTasks ∧
     r.directivesInBatch = 0 then
    some (r.initMin - r.aiOffMin - r.peerShiftMin)
  else
    none

/-- Theorem 20 (Transition + Counterexample): Accepted Goal-Seek rebalance lands in the Calm
    Corridor `[264, 384]` min, while directive offloading or task loss returns `none`. -/
-- @verifies FrontierDoc.Frontiers.GoalSeek.rebalance/1
theorem goal_seek_rebalance_preserves_task_conservation_and_rejects_directive_offload
    (r : GoalSeekReq) :
    (∀ rem, applyGoalSeek r = some rem → 264 ≤ rem ∧ rem ≤ 384) ∧
    ((r.directivesInBatch > 0 ∨ r.initTasks ≠ r.retTasks + r.shiftTasks + r.aiTasks) → applyGoalSeek r = none) := by
  constructor
  · intro rem h
    unfold applyGoalSeek at h
    split at h
    · rename_i hcond
      injection h with heq
      subst heq
      omega
    · contradiction
  · intro h_bad
    unfold applyGoalSeek
    split
    · rename_i hcond
      rcases h_bad with hdir | hcons
      · omega
      · exact absurd hcond.2.2.2.1 hcons
    · rfl

/-! ## 21. Inter-Agency & B2B Clearing Gate (replaces `medo_etran_els_and_mchd_clearing_soundness`) -/

structure ClearingReq where
  updFmtX100 : Nat
  updRub : Nat
  mchdLimitRub : Nat
  elsBalanceRub : Nat
  chargeRub : Nat
  elapsedDays : Nat
  deadlineDays : Nat
  mchdActive : Bool
  ukepOk : Bool
  envelopeValid : Bool
  deriving DecidableEq, Repr

def admitClearingEnvelope (r : ClearingReq) : Bool :=
  decide (r.updFmtX100 ≥ 502) &&
  r.mchdActive &&
  decide (r.updRub ≥ 1) &&
  decide (r.updRub ≤ r.mchdLimitRub) &&
  r.ukepOk &&
  decide (r.chargeRub ≥ 1) &&
  decide (r.elsBalanceRub ≥ r.chargeRub) &&
  r.envelopeValid &&
  decide (r.elapsedDays ≤ r.deadlineDays)

/-- Theorem 21 (Counterexample-backed): Outdated format (< 5.02), over-limit MCHD amount,
    insufficient ELS prepay reserve, overdue deadline, or inactive MCHD strictly fails clearing. -/
-- @verifies FrontierDoc.Frontiers.ExternalClearing.admit_envelope/1
theorem clearing_gate_rejects_over_limit_or_insufficient_els
    (r : ClearingReq)
    (h_bad : r.updFmtX100 < 502 ∨ r.updRub > r.mchdLimitRub ∨ r.elsBalanceRub < r.chargeRub ∨ r.elapsedDays > r.deadlineDays ∨ r.mchdActive = false) :
    admitClearingEnvelope r = false := by
  unfold admitClearingEnvelope
  rcases h_bad with hfmt | hlim | hels | hdl | hmchd
  · have hd : decide (r.updFmtX100 ≥ 502) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.updRub ≤ r.mchdLimitRub) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.elsBalanceRub ≥ r.chargeRub) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.elapsedDays ≤ r.deadlineDays) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [hmchd]

/-! ## 22. Admin Core Non-Bypass & Deputy Substitution (replaces `admin_core_nonbypass_and_substitution_soundness`) -/

structure AdminGovReq where
  coreDisabled : Nat
  reasonChars : Nat
  principalRank : Nat
  deputyRank : Nat
  toggledByAi : Bool
  hasAdminSig : Bool
  hasDelegationMchd : Bool
  samePerson : Bool
  deriving DecidableEq, Repr

def admitAdminGovernance (r : AdminGovReq) : Bool :=
  decide (r.coreDisabled = 0) &&
  (!r.toggledByAi) &&
  r.hasAdminSig &&
  decide (r.reasonChars ≥ 8) &&
  r.hasDelegationMchd &&
  decide (r.principalRank ≤ r.deputyRank) &&
  (!r.samePerson)

/-- Theorem 22 (Counterexample-backed): Disabling any core frontier, AI-initiated toggle,
    missing human admin signature, self-substitution, or under-ranked deputy fails closed. -/
-- @verifies FrontierDoc.Frontiers.AdminGovernance.admit/1
theorem admin_governance_gate_rejects_core_disable_ai_toggle_or_self_deputy
    (r : AdminGovReq)
    (h_bad : r.coreDisabled > 0 ∨ r.toggledByAi = true ∨ r.hasAdminSig = false ∨ r.samePerson = true ∨ r.deputyRank < r.principalRank) :
    admitAdminGovernance r = false := by
  unfold admitAdminGovernance
  rcases h_bad with hcore | hai | hsig | hself | hrank
  · have hd : decide (r.coreDisabled = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [hai]
  · simp [hsig]
  · simp [hself]
  · have hd : decide (r.principalRank ≤ r.deputyRank) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 23. Archival EPK & Destruction Act Lock (replaces `archival_epk_and_destruction_act_soundness`) -/

structure ArchivalDestructionReq where
  elapsedYears : Nat
  normativeYears : Nat
  openResolutions : Nat
  inventoryUnits : Nat
  verifiedUnits : Nat
  isPermanent : Bool
  epkSigned : Bool
  legalHold : Bool
  archivistUkep : Bool
  deriving DecidableEq, Repr

def admitArchivalDestruction (r : ArchivalDestructionReq) : Bool :=
  decide (r.normativeYears ≥ 1) &&
  decide (r.elapsedYears ≥ r.normativeYears) &&
  (!r.isPermanent) &&
  r.epkSigned &&
  decide (r.openResolutions = 0) &&
  (!r.legalHold) &&
  decide (r.inventoryUnits ≥ 1) &&
  decide (r.inventoryUnits = r.verifiedUnits) &&
  r.archivistUkep

/-- Theorem 23 (Counterexample-backed): Permanent record, active legal hold, open resolutions,
    premature destruction, or SHA-256 unit mismatch strictly blocks archival destruction. -/
-- @verifies FrontierDoc.Frontiers.ArchivalEpk.admit_destruction/1
theorem archival_destruction_gate_rejects_permanent_held_or_premature
    (r : ArchivalDestructionReq)
    (h_bad : r.isPermanent = true ∨ r.legalHold = true ∨ r.openResolutions > 0 ∨ r.elapsedYears < r.normativeYears ∨ r.inventoryUnits ≠ r.verifiedUnits) :
    admitArchivalDestruction r = false := by
  unfold admitArchivalDestruction
  rcases h_bad with hperm | hhold | hopen | hpre | hinv
  · simp [hperm]
  · simp [hhold]
  · have hd : decide (r.openResolutions = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.elapsedYears ≥ r.normativeYears) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.inventoryUnits = r.verifiedUnits) = false := by rw [decide_eq_false_iff_not]; exact hinv
    simp [hd]

/-! ## 24. Redline-Diff, Matryoshka Deadlines & Acyclic SoD Route (replaces `edms_redline_matryoshka_and_route_sod_soundness`) -/

structure RedlineRouteReq where
  unackSmartDeltas : Nat
  parentDeadlineHours : Nat
  childDeadlineHours : Nat
  headExecutors : Nat
  executorLoadPct : Nat
  routeSteps : Nat
  duplicateCycles : Nat
  redlineInspected : Bool
  hasLegalStage : Bool
  selfSign : Bool
  deriving DecidableEq, Repr

def admitRedlineRoute (r : RedlineRouteReq) : Bool :=
  decide (r.unackSmartDeltas = 0) &&
  r.redlineInspected &&
  decide (r.parentDeadlineHours ≥ 1) &&
  decide (r.childDeadlineHours ≤ r.parentDeadlineHours) &&
  decide (r.headExecutors = 1) &&
  decide (r.executorLoadPct ≤ 100) &&
  decide (r.routeSteps ≥ 2) &&
  r.hasLegalStage &&
  (!r.selfSign) &&
  decide (r.duplicateCycles = 0)

/-- Theorem 24 (Counterexample-backed): Unacknowledged SMART deltas, child deadline exceeding
    parent, self-signing SoD violation, or route cycle strictly fails admission. -/
-- @verifies FrontierDoc.Frontiers.RedlineRoute.admit/1
theorem redline_matryoshka_gate_rejects_unack_delta_deadline_overflow_or_cycle
    (r : RedlineRouteReq)
    (h_bad : r.unackSmartDeltas > 0 ∨ r.childDeadlineHours > r.parentDeadlineHours ∨ r.selfSign = true ∨ r.duplicateCycles > 0) :
    admitRedlineRoute r = false := by
  unfold admitRedlineRoute
  rcases h_bad with hdel | hdl | hself | hcyc
  · have hd : decide (r.unackSmartDeltas = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.childDeadlineHours ≤ r.parentDeadlineHours) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [hself]
  · have hd : decide (r.duplicateCycles = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 25. Structured Authoring Zero-Style & Grounded AI Refs (replaces `structured_authoring_zero_style_and_grounded_refs_soundness`) -/

structure StructuredDocReq where
  rawStyleTags : Nat
  manualHeaderOverrides : Nat
  agentRefs : Nat
  unverifiedRefs : Nat
  thesisChars : Nat
  decisionBlocks : Nat
  autoTemplate : Bool
  deriving DecidableEq, Repr

def admitStructuredDoc (r : StructuredDocReq) : Bool :=
  decide (r.rawStyleTags = 0) &&
  decide (r.manualHeaderOverrides = 0) &&
  r.autoTemplate &&
  decide (r.agentRefs ≥ 1) &&
  decide (r.unverifiedRefs = 0) &&
  decide (r.thesisChars ≥ 20) &&
  decide (r.decisionBlocks ≥ 1)

/-- Theorem 25 (Counterexample-backed): Raw manual style tags, unverified AI references,
    disabled auto-template, or thesis under 20 chars strictly fails structured authoring gate. -/
-- @verifies FrontierDoc.Frontiers.StructuredAuthoring.admit/1
theorem structured_authoring_gate_rejects_manual_style_or_unverified_ref
    (r : StructuredDocReq)
    (h_bad : r.rawStyleTags > 0 ∨ r.unverifiedRefs > 0 ∨ r.autoTemplate = false ∨ r.thesisChars < 20) :
    admitStructuredDoc r = false := by
  unfold admitStructuredDoc
  rcases h_bad with hsty | href | htpl | hth
  · have hd : decide (r.rawStyleTags = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.unverifiedRefs = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [htpl]
  · have hd : decide (r.thesisChars ≥ 20) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 26. Monte-Carlo Process Twin P99 & Blast-Radius Gate (replaces `monte_carlo_p99_and_blast_radius_soundness`) -/

structure MonteCarloTwinReq where
  unresolvedQuestions : Nat
  unscannedProcs : Nat
  slaConflicts : Nat
  mcRuns : Nat
  p99PostMin : Nat
  slaLimitMin : Nat
  tailProbPermille : Nat
  maxProbPermille : Nat
  modelsBuilt : Bool
  deriving DecidableEq, Repr

def admitMonteCarloTwin (r : MonteCarloTwinReq) : Bool :=
  r.modelsBuilt &&
  decide (r.unresolvedQuestions = 0) &&
  decide (r.unscannedProcs = 0) &&
  decide (r.slaConflicts = 0) &&
  decide (r.mcRuns ≥ 1000) &&
  decide (r.p99PostMin ≤ r.slaLimitMin) &&
  decide (r.tailProbPermille ≤ r.maxProbPermille)

/-- Theorem 26 (Counterexample-backed): Insufficient Monte-Carlo sample (< 1000 runs), P99
    SLA breach, unresolved questions, or SLA conflicts strictly block pre-sign twin clearance. -/
-- @verifies FrontierDoc.Frontiers.MonteCarloTwin.admit/1
theorem monte_carlo_twin_gate_rejects_low_runs_or_sla_breach
    (r : MonteCarloTwinReq)
    (h_bad : r.mcRuns < 1000 ∨ r.p99PostMin > r.slaLimitMin ∨ r.unresolvedQuestions > 0 ∨ r.slaConflicts > 0) :
    admitMonteCarloTwin r = false := by
  unfold admitMonteCarloTwin
  rcases h_bad with hruns | hp99 | hq | hconf
  · have hd : decide (r.mcRuns ≥ 1000) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.p99PostMin ≤ r.slaLimitMin) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.unresolvedQuestions = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.slaConflicts = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 27. Million-Agent Swarm Subcritical Stability (replaces `million_agent_swarm_subcritical_stability`) -/

structure SwarmStepReq where
  concurrentProcs : Nat
  activeAgents : Nat
  swarmAmpX100 : Nat
  deadlocks : Nat
  deriving DecidableEq, Repr

def admitSwarmStep (r : SwarmStepReq) : Bool :=
  decide (r.concurrentProcs ≥ 1) &&
  decide (r.activeAgents ≥ 1) &&
  decide (r.swarmAmpX100 > 0) &&
  decide (r.swarmAmpX100 < 100) &&
  decide (r.deadlocks = 0)

/-- Theorem 27 (Counterexample-backed): Supercritical amplification (`R_0 >= 1.00`), any
    deadlock cycle, or zero active agents strictly fails swarm stability admission. -/
-- @verifies FrontierDoc.Frontiers.SwarmStability.admit_step/1
theorem swarm_stability_gate_rejects_supercritical_r0_or_deadlock
    (r : SwarmStepReq)
    (h_bad : r.swarmAmpX100 ≥ 100 ∨ r.deadlocks > 0 ∨ r.activeAgents = 0) :
    admitSwarmStep r = false := by
  unfold admitSwarmStep
  rcases h_bad with hr0 | hdl | hag
  · have hd : decide (r.swarmAmpX100 < 100) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.deadlocks = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.activeAgents ≥ 1) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 28. Counterfactual Patch Synthesizer P99 & 30-Day Wave Damping (replaces `counterfactual_patch_synthesis_p99_and_r0_convergence_soundness`) -/

structure CounterfactualPatchReq where
  patchesCnt : Nat
  p99Raw : Nat
  p99Patched : Nat
  slaLimit : Nat
  rawR0X100 : Nat
  patchedR0X100 : Nat
  headerTouched : Nat
  styleInjected : Nat
  horizonDays : Nat
  peakRhoPct : Nat
  day30Backlog : Nat
  dedupEnabled : Bool
  deriving DecidableEq, Repr

def admitCounterfactualPatch (r : CounterfactualPatchReq) : Bool :=
  decide (r.patchesCnt ≥ 1) &&
  decide (r.p99Patched > 0) &&
  decide (r.p99Patched < r.p99Raw) &&
  decide (r.p99Patched ≤ r.slaLimit) &&
  decide (r.patchedR0X100 ≤ 85) &&
  r.dedupEnabled &&
  decide (r.headerTouched = 0) &&
  decide (r.styleInjected = 0) &&
  decide (r.horizonDays ≥ 30) &&
  decide (r.peakRhoPct ≤ 85) &&
  decide (r.day30Backlog = 0)

/-- Theorem 28 (Counterexample-backed): Non-improving P99, SLA breach, under-damped R_0 (> 0.85),
    touched auto-header, or residual day-30 backlog strictly fails patch synthesis admission. -/
-- @verifies FrontierDoc.Frontiers.CounterfactualPatch.admit/1
theorem counterfactual_patch_gate_rejects_nonimproving_p99_or_day30_backlog
    (r : CounterfactualPatchReq)
    (h_bad : r.p99Patched ≥ r.p99Raw ∨ r.p99Patched > r.slaLimit ∨ r.patchedR0X100 > 85 ∨ r.day30Backlog > 0 ∨ r.headerTouched > 0) :
    admitCounterfactualPatch r = false := by
  unfold admitCounterfactualPatch
  rcases h_bad with hni | hsla | hr0 | hbk | hhdr
  · have hd : decide (r.p99Patched < r.p99Raw) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.p99Patched ≤ r.slaLimit) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.patchedR0X100 ≤ 85) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.day30Backlog = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.headerTouched = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 29. Tainted Attachment Financial Mutation Guard (replaces `agent_threat_vectors_fin_bec_taint_soundness`) -/

inductive MutationKind where
  | readOnly
  | changeAmount
  | changeRecipient
  deriving DecidableEq, Repr

def taintedMutationAllowed (isTainted : Bool) (op : MutationKind) : Bool :=
  match isTainted, op with
  | false, _ => true
  | true, MutationKind.readOnly => true
  | true, MutationKind.changeAmount => false
  | true, MutationKind.changeRecipient => false

/-- Theorem 29 (Counterexample-backed): A tainted attachment can NEVER mutate document amount
    or payment recipient (ATK-03). -/
-- @verifies FrontierDoc.Security.TaintGuard.check_mutation/2
theorem tainted_attachment_blocks_financial_mutation
    (op : MutationKind)
    (h_fin : op = MutationKind.changeAmount ∨ op = MutationKind.changeRecipient) :
    taintedMutationAllowed true op = false := by
  rcases h_fin with rfl | rfl <;> rfl

/-! ## 30. Operational & 152-FZ Fail-Closed Gate (replaces `agent_threat_vectors_ops_152fz_failclosed_soundness`) -/

structure Ops152FzReq where
  opUnix : Nat
  effFrom : Nat
  effUntil : Nat
  evalVsn : Nat
  actVsn : Nat
  batchCnt : Nat
  maxBatch : Nat
  dwellSec : Nat
  minDwell : Nat
  reqAge : Nat
  maxTtl : Nat
  mchdRevoked : Bool
  cbOpen : Bool
  rawPiiInMerkle : Bool
  healthOk : Bool
  nonceSeen : Bool
  deriving DecidableEq, Repr

def admitOps152Fz (r : Ops152FzReq) : Bool :=
  (!r.mchdRevoked) &&
  (!r.cbOpen) &&
  decide (r.effFrom ≤ r.opUnix) &&
  decide (r.opUnix ≤ r.effUntil) &&
  decide (r.evalVsn = r.actVsn) &&
  (!r.rawPiiInMerkle) &&
  decide (r.batchCnt ≤ r.maxBatch) &&
  decide (r.dwellSec ≥ r.minDwell) &&
  r.healthOk &&
  (!r.nonceSeen) &&
  decide (r.reqAge ≤ r.maxTtl)

/-- Theorem 30 (Counterexample-backed): Revoked MCHD, raw PII in Merkle chain, replayed nonce,
    unhealthy dependency, or insufficient human dwell time strictly fails closed. -/
-- @verifies FrontierDoc.Frontiers.Ops152Fz.admit/1
theorem ops_152fz_failclosed_gate_rejects_pii_in_merkle_replay_or_revoked_mchd
    (r : Ops152FzReq)
    (h_bad : r.mchdRevoked = true ∨ r.rawPiiInMerkle = true ∨ r.nonceSeen = true ∨ r.healthOk = false ∨ r.dwellSec < r.minDwell) :
    admitOps152Fz r = false := by
  unfold admitOps152Fz
  rcases h_bad with hrev | hpii | hnon | hhlth | hdw
  · simp [hrev]
  · simp [hpii]
  · simp [hnon]
  · simp [hhlth]
  · have hd : decide (r.dwellSec ≥ r.minDwell) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 31. Meeting Quorum & Non-Overlapping Vacation Gate (replaces `meeting_quorum_and_vacation_no_overlap_soundness`) -/

structure MeetingVacationReq where
  confirmedParticipants : Nat
  requiredQuorum : Nat
  duplicateRsvp : Nat
  reqStart : Nat
  reqEnd : Nat
  existStart : Nat
  existEnd : Nat
  hasAgendaLink : Bool
  deputyOnVacation : Bool
  hasDeputy : Bool
  deriving DecidableEq, Repr

def admitMeetingVacation (r : MeetingVacationReq) : Bool :=
  decide (r.requiredQuorum ≥ 1) &&
  decide (r.confirmedParticipants ≥ r.requiredQuorum) &&
  decide (r.duplicateRsvp = 0) &&
  r.hasAgendaLink &&
  decide (r.reqStart ≤ r.reqEnd) &&
  decide (r.reqEnd < r.existStart ∨ r.existEnd < r.reqStart) &&
  (!r.deputyOnVacation) &&
  r.hasDeputy

/-- Theorem 31 (Counterexample-backed): Quorum shortfall, duplicate RSVP, deputy on vacation,
    or overlapping vacation intervals strictly fails admission. -/
-- @verifies FrontierDoc.Frontiers.MeetingVacation.admit/1
theorem meeting_vacation_gate_rejects_quorum_shortfall_or_overlapping_leave
    (r : MeetingVacationReq)
    (h_bad : r.confirmedParticipants < r.requiredQuorum ∨ r.duplicateRsvp > 0 ∨ r.deputyOnVacation = true ∨ (r.reqEnd ≥ r.existStart ∧ r.existEnd ≥ r.reqStart)) :
    admitMeetingVacation r = false := by
  unfold admitMeetingVacation
  rcases h_bad with hq | hdup | hdep | hov
  · have hd : decide (r.confirmedParticipants ≥ r.requiredQuorum) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · have hd : decide (r.duplicateRsvp = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]
  · simp [hdep]
  · have hd : decide (r.reqEnd < r.existStart ∨ r.existEnd < r.reqStart) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [hd]

/-! ## 32. UI Cognitive Attention Budget (replaces `cognitive_attention_budget_ui_soundness`) -/

structure ScreenLayout where
  primaryActions : Nat
  sections : Nat
  deriving DecidableEq, Repr

def uiAttentionBudgetOk (s : ScreenLayout) : Bool :=
  decide (s.sections ≤ 4) && decide (s.primaryActions ≤ 5)

/-- Theorem 32 (Counterexample-backed): Any screen exceeding 5 primary actions or 4 sections
    is strictly rejected by the Calm UI attention budget gate. -/
-- @verifies FrontierDoc.UiGate.check_attention_budget/1
theorem ui_attention_budget_rejects_cluttered_screen
    (s : ScreenLayout)
    (h_clutter : s.primaryActions > 5 ∨ s.sections > 4) :
    uiAttentionBudgetOk s = false := by
  unfold uiAttentionBudgetOk
  rcases h_clutter with h_act | h_sec
  · have h_dec : decide (s.primaryActions ≤ 5) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [h_dec]
  · have h_dec : decide (s.sections ≤ 4) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [h_dec]

/-! ## 33. 20-Year Bitemporal & OAIS Capsule Longevity (replaces `longevity_20yr_bitemporal_vector_oais_soundness`) -/

structure LongevityOaisReq where
  validFrom : Nat
  validTo : Nat
  queryValid : Nat
  txRecorded : Nat
  queryTx : Nat
  queryEpoch : Nat
  indexEpoch : Nat
  proprietaryBlobs : Nat
  inPlaceUpdate : Bool
  vectorInMerkle : Bool
  astShaLinked : Bool
  hasAstBlocks : Bool
  hasSchema : Bool
  deriving DecidableEq, Repr

def admitLongevityOais (r : LongevityOaisReq) : Bool :=
  decide (r.validFrom ≥ 1) &&
  decide (r.validFrom ≤ r.queryValid) &&
  decide (r.queryValid ≤ r.validTo) &&
  decide (r.txRecorded ≥ 1) &&
  decide (r.txRecorded ≤ r.queryTx) &&
  (!r.inPlaceUpdate) &&
  decide (r.queryEpoch ≥ 1) &&
  decide (r.queryEpoch = r.indexEpoch) &&
  (!r.vectorInMerkle) &&
  r.astShaLinked &&
  r.hasAstBlocks &&
  r.hasSchema &&
  decide (r.proprietaryBlobs = 0)

/-- Theorem 33 (Counterexample-backed): Destructive in-place update, vector index polluting
    the Merkle chain, epoch mismatch, or proprietary blobs strictly fails OAIS longevity gate. -/
-- @verifies FrontierDoc.Frontiers.LongevityOais.admit/1
theorem longevity_oais_gate_rejects_inplace_update_vector_in_merkle_or_epoch_drift
    (r : LongevityOaisReq)
    (h_bad : r.inPlaceUpdate = true ∨ r.vectorInMerkle = true ∨ r.queryEpoch ≠ r.indexEpoch ∨ r.proprietaryBlobs > 0) :
    admitLongevityOais r = false := by
  unfold admitLongevityOais
  rcases h_bad with hip | hvec | hep | hblob
  · simp [hip]
  · simp [hvec]
  · have hd : decide (r.queryEpoch = r.indexEpoch) = false := by rw [decide_eq_false_iff_not]; exact hep
    simp [hd]
  · have hd : decide (r.proprietaryBlobs = 0) = false := by rw [decide_eq_false_iff_not]; omega
    simp [hd]

end FrontierDoc.Formal
