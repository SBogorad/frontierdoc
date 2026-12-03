/-
  FrontierDoc v66.2.1 (ADR-008 Step A) — Applied Domain Specification: Crew Briefing & Shift Admission
  Extracted out of core `FrontierDocInvariants.lean` into `formal/applied/`.
-/
namespace FrontierDoc.Applied.CrewBriefing

structure ShiftAdmissionReq where
  ackedDepots : Nat
  totalDepots : Nat
  offlineHours : Nat
  crewBriefed : Bool
  deriving DecidableEq, Repr

def shiftAdmissionAllowed (r : ShiftAdmissionReq) : Bool :=
  r.crewBriefed && decide (r.totalDepots >= 1) && decide (r.ackedDepots >= r.totalDepots) && decide (r.offlineHours <= 72)

/-- Counterexample-backed applied invariant: unbriefed crew, unacked depot, or >72h offline delay
    is strictly rejected regardless of all other fields. -/
-- @verifies FrontierDoc.Frontiers.CrewBriefing.check/1
theorem shift_admission_rejects_invalid_counterexamples
    (r : ShiftAdmissionReq)
    (h_bad : r.crewBriefed = false ∨ r.ackedDepots < r.totalDepots ∨ r.offlineHours > 72) :
    shiftAdmissionAllowed r = false := by
  unfold shiftAdmissionAllowed
  rcases h_bad with h1 | h2 | h3
  · simp [h1]
  · have h_dec : decide (r.ackedDepots >= r.totalDepots) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [h_dec]
  · have h_dec : decide (r.offlineHours <= 72) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [h_dec]

end FrontierDoc.Applied.CrewBriefing
