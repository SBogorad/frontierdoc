-- FrontierDoc v58.0.0 — Formal Invariants for Stochastic Deadline Risk Forecaster
-- Author: Agent Laplace (Clean-Room MIT, Zero-Import Core Lean 4.9.0)
-- Layer I Freeze (ADR-001) respected: companion formal module only.

namespace FrontierDoc.DeadlineRiskInvariants

/-- Clamp any risk value in basis points into [0, 10000] (0.00% .. 100.00%). -/
def clampBp (x : Nat) : Nat :=
  if x ≤ 10000 then x else 10000

/-- Maximum safe executor utilization in basis points (85.00%), aligned with PotentialGuard. -/
def maxSafeLoadBp : Nat := 8500

/-- Deterministic integer slip-risk score in basis points [0, 10000].
    Matches the exact integer core of FrontierDoc.DeadlineRiskForecaster. -/
def riskScoreBp (remainingWork remainingDays loadBp : Nat) : Nat :=
  if remainingWork = 0 then
    0
  else if remainingDays = 0 then
    10000
  else
    clampBp ((remainingWork * 5000) / remainingDays + loadBp / 2)

/-- Cascade delay propagation along a task dependency edge. -/
def cascadeDelay (upstreamDelay localSlip : Nat) : Nat :=
  upstreamDelay + localSlip

/-- Safe reassignment gate: target assignee must remain at or below 85% load. -/
def canReassign (targetCurrentLoadBp taskLoadBp : Nat) : Bool :=
  if targetCurrentLoadBp + taskLoadBp ≤ maxSafeLoadBp then true else false

/-- DR-01: Risk score is always bounded by 10000 basis points (100%). -/
theorem risk_score_bounded (w d loadBp : Nat) :
    riskScoreBp w d loadBp ≤ 10000 := by
  unfold riskScoreBp clampBp
  split
  · omega
  · split
    · omega
    · split <;> omega

/-- DR-02: Any unfinished task with zero remaining days has certain slip (10000 bp). -/
theorem past_due_is_certain_slip (w loadBp : Nat) (hw : w > 0) :
    riskScoreBp w 0 loadBp = 10000 := by
  unfold riskScoreBp
  split
  · omega
  · split <;> omega

/-- DR-03: Any completed task (remainingWork = 0) has zero slip risk. -/
theorem completed_task_zero_risk (d loadBp : Nat) :
    riskScoreBp 0 d loadBp = 0 := by
  unfold riskScoreBp
  split <;> omega

/-- DR-04: Slip risk is monotone non-decreasing with executor utilization. -/
theorem risk_monotone_in_load (w d l1 l2 : Nat) (hle : l1 ≤ l2) :
    riskScoreBp w d l1 ≤ riskScoreBp w d l2 := by
  unfold riskScoreBp clampBp
  split
  · omega
  · split
    · omega
    · split <;> split <;> omega

/-- DR-05: Cascade delay never shrinks below either upstream delay or local slip. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem cascade_delay_non_decreasing (upstreamDelay localSlip : Nat) :
    upstreamDelay ≤ cascadeDelay upstreamDelay localSlip ∧
    localSlip ≤ cascadeDelay upstreamDelay localSlip := by
  unfold cascadeDelay
  omega

/-- DR-06: Approved reassignment strictly preserves the 85% (8500 bp) utilization cap. -/
theorem reassignment_respects_85_cap (targetLoad taskLoad : Nat)
    (h : canReassign targetLoad taskLoad = true) :
    targetLoad + taskLoad ≤ maxSafeLoadBp := by
  unfold canReassign at h
  unfold maxSafeLoadBp at h ⊢
  split at h
  · omega
  · cases h

/-- DR-07: Combined soundness theorem bundling DR-01..DR-06. -/
theorem deadline_risk_full_soundness
    (w d l1 l2 upstream localSlip targetLoad taskLoad : Nat)
    (hle : l1 ≤ l2)
    (hcap : canReassign targetLoad taskLoad = true) :
    riskScoreBp w d l1 ≤ 10000 ∧
    riskScoreBp w d l1 ≤ riskScoreBp w d l2 ∧
    upstream ≤ cascadeDelay upstream localSlip ∧
    targetLoad + taskLoad ≤ maxSafeLoadBp := by
  refine ⟨?_, ?_, ?_, ?_⟩
  · exact risk_score_bounded w d l1
  · exact risk_monotone_in_load w d l1 l2 hle
  · exact (cascade_delay_non_decreasing upstream localSlip).1
  · exact reassignment_respects_85_cap targetLoad taskLoad hcap

end FrontierDoc.DeadlineRiskInvariants
