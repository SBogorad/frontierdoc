/-
  FrontierDoc (UKLAD) - Wave 2.3 Live CRDT->Merkle & Log-to-Preset Invariants
  Lean 4.9.0 standalone (zero external imports, constructive proofs).
  Aegis Directive 2026-12-11-dev-v0.1.0-aegis-directive-wave2-3-kickoff-archimedes-and-laplace Section 2.
-/

namespace FrontierDoc.Wave23LiveCrdtAndPresets

inductive LiveEditOp where
  | insertBlock
  | updateBlock
  | deleteBlockDraft
  deriving DecidableEq, Repr

structure LiveSessionModel where
  pendingOps : Nat
  walEntries : Nat
  deriving DecidableEq, Repr

/-- Ephemeral live typing op: increments pendingOps, leaves Merkle WAL count strictly unchanged (+0). -/
def applyLiveOp (s : LiveSessionModel) : LiveEditOp -> LiveSessionModel
  | LiveEditOp.insertBlock => { pendingOps := s.pendingOps + 1, walEntries := s.walEntries }
  | LiveEditOp.updateBlock => { pendingOps := s.pendingOps + 1, walEntries := s.walEntries }
  | LiveEditOp.deleteBlockDraft => { pendingOps := s.pendingOps + 1, walEntries := s.walEntries }

/-- Applies a list of ephemeral live CRDT edits in an active editing session. -/
def applyLiveStream (s : LiveSessionModel) : List LiveEditOp -> LiveSessionModel
  | [] => s
  | op :: rest => applyLiveStream (applyLiveOp s op) rest

/-- Explicit commit into Merkle WAL: requires pendingOps > 0 and valid RFC 8785 JCS canonicalization. -/
def explicitCommit (s : LiveSessionModel) (jcsValid : Bool) : LiveSessionModel :=
  if decide (0 < s.pendingOps) && jcsValid then
    { pendingOps := 0, walEntries := s.walEntries + 1 }
  else
    s

inductive S16IncomingEvent where
  | autoImportUpdate
  | repeatedAutoImportSync
  deriving DecidableEq, Repr

structure S16CollisionOutcome where
  activeValue : Nat
  humanValue : Nat
  autoImportValue : Nat
  humanOverridePreserved : Bool
  diffMergeAvailable : Bool
  deriving DecidableEq, Repr

/-- Deterministic S-16 collision resolution: human manual edit unconditionally wins; both states remain available. -/
def resolveS16Collision (ev : S16IncomingEvent) (humanVal autoVal : Nat) : S16CollisionOutcome :=
  match ev with
  | S16IncomingEvent.autoImportUpdate =>
      { activeValue := humanVal
        humanValue := humanVal
        autoImportValue := autoVal
        humanOverridePreserved := true
        diffMergeAvailable := true }
  | S16IncomingEvent.repeatedAutoImportSync =>
      { activeValue := humanVal
        humanValue := humanVal
        autoImportValue := autoVal
        humanOverridePreserved := true
        diffMergeAvailable := true }

inductive PresetOp where
  | extractClauseMetadata
  | classifyDocumentType
  | buildDiffSummary
  | checkS16Dependencies
  | routeForHumanReview
  | signDocument63Fz
  | physicalDelete405
  deriving DecidableEq, Repr

def presetOpAllowed : PresetOp -> Bool
  | PresetOp.extractClauseMetadata => true
  | PresetOp.classifyDocumentType => true
  | PresetOp.buildDiffSummary => true
  | PresetOp.checkS16Dependencies => true
  | PresetOp.routeForHumanReview => true
  | PresetOp.signDocument63Fz => false
  | PresetOp.physicalDelete405 => false

structure PresetCompileRequest where
  frequency : Nat
  minFrequency : Nat
  avgTokens : Nat
  stabilityBps : Nat
  minStabilityBps : Nat
  piiLeaks : Nat
  op : PresetOp
  deriving DecidableEq, Repr

def canCompilePreset (r : PresetCompileRequest) : Bool :=
  decide (r.piiLeaks = 0)
    && decide (r.minFrequency <= r.frequency)
    && decide (r.minStabilityBps <= r.stabilityBps)
    && decide (r.stabilityBps <= 10000)
    && decide (0 < r.avgTokens)
    && presetOpAllowed r.op

/-- W23-01: Single live CRDT edit never mutates Merkle WAL count (+0).
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam::apply_live_crdt_op -/
theorem w23_01_live_typing_preserves_wal_count_zero_delta
    (s : LiveSessionModel) (op : LiveEditOp) :
    (applyLiveOp s op).walEntries = s.walEntries ∧
    (applyLiveOp s op).pendingOps = s.pendingOps + 1 := by
  cases op with
  | insertBlock => simp [applyLiveOp]
  | updateBlock => simp [applyLiveOp]
  | deleteBlockDraft => simp [applyLiveOp]

/-- W23-02: Any stream of live CRDT edits leaves Merkle WAL count strictly unchanged (+0).
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam::apply_live_crdt_ops -/
theorem w23_02_live_stream_preserves_wal_count_zero_delta
    (ops : List LiveEditOp) (s : LiveSessionModel) :
    (applyLiveStream s ops).walEntries = s.walEntries ∧
    (applyLiveStream s ops).pendingOps = s.pendingOps + ops.length := by
  induction ops generalizing s with
  | nil =>
      simp [applyLiveStream]
  | cons op rest ih =>
      simp only [applyLiveStream, List.length_cons]
      have hStep := w23_01_live_typing_preserves_wal_count_zero_delta s op
      have hRest := ih (applyLiveOp s op)
      constructor
      · rw [hRest.1, hStep.1]
      · rw [hRest.2, hStep.2]
        omega

/-- W23-03: Valid explicit commit with pendingOps > 0 and RFC 8785 JCS produces strictly +1 WAL entry.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam::commit_live_session -/
theorem w23_03_explicit_commit_increments_wal_by_exactly_one
    (s : LiveSessionModel) (jcsValid : Bool)
    (hPending : 0 < s.pendingOps) (hJcs : jcsValid = true) :
    (explicitCommit s jcsValid).walEntries = s.walEntries + 1 ∧
    (explicitCommit s jcsValid).pendingOps = 0 := by
  by_cases hPos : 0 < s.pendingOps
  · simp [explicitCommit, hPos, hJcs]
  · exact False.elim (hPos hPending)

/-- W23-04: Commit is fail-closed (+0 WAL) whenever RFC 8785 JCS fails or pendingOps = 0.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam::commit_live_session -/
theorem w23_04_commit_blocked_without_rfc8785_jcs_or_pending_ops
    (s : LiveSessionModel) (jcsValid : Bool)
    (hBlock : jcsValid = false ∨ s.pendingOps = 0) :
    (explicitCommit s jcsValid).walEntries = s.walEntries := by
  cases hBlock with
  | inl hJcs =>
      simp [explicitCommit, hJcs]
  | inr hZero =>
      simp [explicitCommit, hZero]

/-- W23-05: S-16 collision resolution unconditionally prioritizes human edits and preserves diff-merge.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/live_crdt_commit.gleam::resolve_s16_collision -/
theorem w23_05_s16_human_override_unconditionally_wins_over_auto_import
    (ev : S16IncomingEvent) (humanVal autoVal : Nat) :
    let out := resolveS16Collision ev humanVal autoVal
    out.activeValue = humanVal ∧
    out.autoImportValue = autoVal ∧
    out.humanOverridePreserved = true ∧
    out.diffMergeAvailable = true := by
  cases ev with
  | autoImportUpdate => simp [resolveS16Collision]
  | repeatedAutoImportSync => simp [resolveS16Collision]

/-- W23-06 (152-FZ): Any non-zero pii_leaks unconditionally blocks Log-to-Preset compilation.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/log_to_preset.gleam::validate_anonymized_trace -/
theorem w23_06_log_to_preset_rejects_any_pii_leak_152fz
    (r : PresetCompileRequest)
    (hLeak : r.piiLeaks ≠ 0) :
    canCompilePreset r = false := by
  by_cases hZero : r.piiLeaks = 0
  · exact False.elim (hLeak hZero)
  · simp [canCompilePreset, hZero]

/-- W23-07 (Futamura 1st projection): Any compiled preset guarantees zero PII leaks and threshold satisfaction.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/log_to_preset.gleam::compile_trace_to_preset -/
theorem w23_07_log_to_preset_enforces_futamura_threshold_and_zero_pii
    (r : PresetCompileRequest)
    (hOk : canCompilePreset r = true) :
    r.piiLeaks = 0 ∧
    r.minFrequency ≤ r.frequency ∧
    r.minStabilityBps ≤ r.stabilityBps ∧
    r.stabilityBps ≤ 10000 ∧
    0 < r.avgTokens := by
  simp only [canCompilePreset, Bool.and_eq_true, decide_eq_true_eq] at hOk
  rcases hOk with ⟨⟨⟨⟨⟨hPii, hFreq⟩, hStab⟩, hBound⟩, hTok⟩, _⟩
  exact ⟨hPii, hFreq, hStab, hBound, hTok⟩

/-- W23-08 (63-FZ & HTTP 405): Presets can never compile sign or physical DELETE operations.
    @verifies packages/shared_contracts/src/frontierdoc_shared_contracts/log_to_preset.gleam::parse_preset_step_wire -/
theorem w23_08_preset_never_compiles_sign_63fz_or_delete_405
    (r : PresetCompileRequest)
    (hForbidden : r.op = PresetOp.signDocument63Fz ∨ r.op = PresetOp.physicalDelete405) :
    canCompilePreset r = false := by
  cases hForbidden with
  | inl hSign =>
      simp [canCompilePreset, presetOpAllowed, hSign]
  | inr hDel =>
      simp [canCompilePreset, presetOpAllowed, hDel]

end FrontierDoc.Wave23LiveCrdtAndPresets
