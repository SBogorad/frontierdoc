/-
  FrontierDoc v66.2.1 (ADR-008 Step A) — Applied Runtime Specification: BEAM Actor Mailbox Backpressure
  Extracted out of core `FrontierDocInvariants.lean` into `formal/applied/`.
-/
namespace FrontierDoc.Applied.BeamMailbox

structure MailboxState where
  depth : Nat
  maxWatermark : Nat
  deriving DecidableEq, Repr

def admitMessage (st : MailboxState) : Option MailboxState :=
  if st.maxWatermark >= 10 && st.depth < st.maxWatermark then
    some { st with depth := st.depth + 1 }
  else
    none

/-- Transition + counterexample invariant: `admitMessage` preserves `depth ≤ maxWatermark`
    and `maxWatermark ≥ 10`, AND strictly rejects when `depth ≥ maxWatermark`. -/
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

end FrontierDoc.Applied.BeamMailbox
