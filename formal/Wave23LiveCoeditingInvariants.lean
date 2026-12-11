/-
  FrontierDoc — Open Enterprise Edition (dev/v0.1.0, Layer II)
  Module: formal/Wave23LiveCoeditingInvariants.lean
  Basis: ADR-012 §5.1 Wave 2.3a (Live Co-Editing + Bounded BEAM Coordinator TTL + PostgreSQL 16 Truth)

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (src/, ADR-001) untouched (0 bytes diff).
  - 5 formal theorems: W23-LIVE-01..05.
-/

namespace FrontierDoc.Formal.Wave23LiveCoediting

inductive LiveDocStatus where
  | draft
  | in_review
  | signed
  | archived
  deriving DecidableEq, Repr

def isMutableLiveStatus (s : LiveDocStatus) : Bool :=
  match s with
  | .draft | .in_review => true
  | .signed | .archived => false

/-- Live co-editing patch admission predicate (W23-LIVE-01..03). -/
def admitLivePatch
    (status : LiveDocStatus)
    (baseRev currentRev : Nat)
    (leaseValid isAiSignature flushedToPg : Bool) : Bool :=
  isMutableLiveStatus status &&
  decide (baseRev = currentRev) &&
  leaseValid &&
  (!isAiSignature) &&
  flushedToPg

/-- Hard upper bound on short-lived BEAM Live session coordinator TTL (300s, ADR-012 §5.1). -/
def maxCoordinatorTtlSeconds : Nat := 300

def validCoordinatorLease (ttlSeconds maxTtlSeconds : Nat) : Bool :=
  decide (0 < ttlSeconds) &&
  decide (ttlSeconds ≤ maxTtlSeconds) &&
  decide (maxTtlSeconds ≤ maxCoordinatorTtlSeconds)

/-- PostgreSQL 16 durable revision transition on admitted Live patch (W23-LIVE-05). -/
def nextLiveRevision (currentRev : Nat) (patchAdmitted : Bool) : Nat :=
  if patchAdmitted then currentRev + 1 else currentRev

/-! ### 5 Formal Theorems -/

/-- W23-LIVE-01: Signed and Archived documents are unconditionally immutable in Live co-editing mode. -/
theorem w23_live01_signed_and_archived_immutable_in_live_mode
    (baseRev currentRev : Nat) (leaseValid isAiSignature flushedToPg : Bool) :
    admitLivePatch .signed baseRev currentRev leaseValid isAiSignature flushedToPg = false ∧
    admitLivePatch .archived baseRev currentRev leaseValid isAiSignature flushedToPg = false := by
  constructor <;> simp [admitLivePatch, isMutableLiveStatus]

/-- W23-LIVE-02: Optimistic concurrency — a stale base revision is always rejected. -/
theorem w23_live02_stale_revision_always_rejected
    (status : LiveDocStatus) (baseRev currentRev : Nat)
    (leaseValid isAiSignature flushedToPg : Bool)
    (hStale : baseRev ≠ currentRev) :
    admitLivePatch status baseRev currentRev leaseValid isAiSignature flushedToPg = false := by
  have hd : decide (baseRev = currentRev) = false := by
    rw [decide_eq_false_iff_not]; exact hStale
  cases status <;> simp [admitLivePatch, isMutableLiveStatus, hd]

/-- W23-LIVE-03: AI e-signature remains unconditionally forbidden inside Live co-editing sessions (63-FZ). -/
theorem w23_live03_ai_signature_forbidden_in_live_session
    (status : LiveDocStatus) (baseRev currentRev : Nat)
    (leaseValid flushedToPg : Bool) :
    admitLivePatch status baseRev currentRev leaseValid true flushedToPg = false := by
  cases status <;> cases leaseValid <;> cases flushedToPg <;>
    simp [admitLivePatch, isMutableLiveStatus]

/-- W23-LIVE-04: Coordinator TTL is strictly bounded (0 < ttl <= maxTtl <= 300s); no immortal actors. -/
theorem w23_live04_coordinator_ttl_strictly_bounded_and_gc_required
    (ttlSeconds maxTtlSeconds : Nat) :
    (ttlSeconds = 0 → validCoordinatorLease ttlSeconds maxTtlSeconds = false) ∧
    (maxTtlSeconds < ttlSeconds → validCoordinatorLease ttlSeconds maxTtlSeconds = false) ∧
    (maxCoordinatorTtlSeconds < maxTtlSeconds → validCoordinatorLease ttlSeconds maxTtlSeconds = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro h0
    have hd : decide (0 < ttlSeconds) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [validCoordinatorLease, hd]
  · intro hOver
    have hd : decide (ttlSeconds ≤ maxTtlSeconds) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [validCoordinatorLease, hd]
  · intro hCap
    have hd : decide (maxTtlSeconds ≤ maxCoordinatorTtlSeconds) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [validCoordinatorLease, hd]

/-- W23-LIVE-05: Flushed Live patch strictly increments durable PostgreSQL revision and never rolls back. -/
theorem w23_live05_checkpoint_flush_preserves_pg_truth_and_monotonic_rev
    (currentRev : Nat) (patchAdmitted : Bool) :
    currentRev ≤ nextLiveRevision currentRev patchAdmitted ∧
    (patchAdmitted = true → currentRev < nextLiveRevision currentRev patchAdmitted) := by
  constructor
  · cases patchAdmitted <;> simp [nextLiveRevision] <;> omega
  · intro hAdm
    simp [nextLiveRevision, hAdm]

end FrontierDoc.Formal.Wave23LiveCoediting
