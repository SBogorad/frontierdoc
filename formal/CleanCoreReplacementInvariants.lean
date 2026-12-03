/-
  FrontierDoc v66.2 — Counterexample-Backed Replacements for Tautologies in FrontierDocInvariants.lean
  Replaces:
    - monotonic_version_strict (removed: bare Nat arithmetic)
    - mailbox_backpressure_soundness (replaced with transition + counterexample rejection)
    - unbriefed_crew_yavka_prohibition_soundness (replaced with admission gate + counterexample rejection)
-/
namespace FrontierDoc.CleanCoreInvariants

structure MailboxState where
  depth : Nat
  maxWatermark : Nat
  deriving DecidableEq, Repr

def admitMessage (st : MailboxState) : Option MailboxState :=
  if st.maxWatermark >= 10 && st.depth < st.maxWatermark then
    some { st with depth := st.depth + 1 }
  else
    none

/-- Real transition invariant: admitting a message from any valid mailbox state
    never exceeds `maxWatermark`, AND a full mailbox (`depth = maxWatermark`) is rejected. -/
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
      injection h with h_eq
      subst h_eq
      have h_and := Bool.and_eq_true_iff.mp hcond
      constructor
      · have h_lt : st.depth < st.maxWatermark := decide_eq_true_iff.mp h_and.2
        omega
      · exact decide_eq_true_iff.mp h_and.1
    · contradiction
  · intro h_full
    unfold admitMessage
    split
    · rename_i hcond
      have h_and := Bool.and_eq_true_iff.mp hcond
      have h_lt : st.depth < st.maxWatermark := decide_eq_true_iff.mp h_and.2
      omega
    · rfl

structure ShiftAdmissionReq where
  ackedDepots : Nat
  totalDepots : Nat
  offlineHours : Nat
  crewBriefed : Bool
  deriving DecidableEq, Repr

def shiftAdmissionAllowed (r : ShiftAdmissionReq) : Bool :=
  r.crewBriefed && decide (r.totalDepots >= 1) && decide (r.ackedDepots >= r.totalDepots) && decide (r.offlineHours <= 72)

/-- Negative counterexample theorem (Hermes #599): an unbriefed crew OR an unacked depot
    is strictly rejected by `shiftAdmissionAllowed` regardless of all other fields. -/
-- @verifies FrontierDoc.Frontiers.CrewBriefing.check/1
theorem shift_admission_rejects_unbriefed_or_unacked
    (r : ShiftAdmissionReq)
    (h_bad : r.crewBriefed = false ∨ r.ackedDepots < r.totalDepots) :
    shiftAdmissionAllowed r = false := by
  unfold shiftAdmissionAllowed
  rcases h_bad with h_unbriefed | h_unacked
  · simp [h_unbriefed]
  · have h_dec : decide (r.ackedDepots >= r.totalDepots) = false := by
      rw [decide_eq_false_iff_not]
      omega
    simp [h_dec]

end FrontierDoc.CleanCoreInvariants
