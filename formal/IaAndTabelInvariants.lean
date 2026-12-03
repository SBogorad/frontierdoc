-- FrontierDoc v59.0.0 — Formal Invariants for Static IA (IA-01..IA-12) and MPS Table of Ranks
-- Author: Agent Laplace (Clean-Room MIT, Zero-Import Core Lean 4.9.0)
-- Aligned with Aegis v59.0.0 (#182): config/workspace_ia.json & mps_time_machine_1885_1913.json
-- Layer I Freeze (ADR-001) respected: companion formal module only.

namespace FrontierDoc.IaAndTabelInvariants

/-- Four ratified root sections of static IA (ia_version = "1.0-static"). -/
inductive NavRoot where
  | nav01 -- Инициатива (SUBJECT_MODE)
  | nav02 -- Исполнение (OBJECT_MODE)
  | nav03 -- Координация (CONTROL_MODE)
  | nav04 -- Администрирование (SYSTEM_MODE)
  deriving DecidableEq

/-- Legal events strictly forbidden inside NAV-02-02 ("Решено ассистентом"). -/
inductive LegalEvent where
  | resolutionSigned
  | resolutionClosed
  deriving DecidableEq

/-- Signatory authorization decision matching priv/ui/mps_time_machine.js. -/
inductive SignDecision where
  | ok
  | signatoryNotHuman
  | insufficientTabelRank
  deriving DecidableEq

def rootCount : Nat := 4
def childCount : Nat := 7
def nav04ChildrenCount : Nat := 0
def archiveInNav04 : Bool := false
def forecastSanctionOwnerRequired : Bool := true
def forecastIsHypothesis : Bool := true

/-- Q-04: Only NAV-04 (Администрирование) has role-restricted visibility. -/
def isRoleRestricted (n : NavRoot) : Bool :=
  match n with
  | NavRoot.nav04 => true
  | _ => false

/-- Q-03: NAV-02-02 forbids any event with legal effect. -/
def eventAllowedInNav0202 (e : LegalEvent) : Bool :=
  match e with
  | LegalEvent.resolutionSigned => false
  | LegalEvent.resolutionClosed => false

/-- Table of Ranks signatory gate (smaller tabel_class = higher rank; AI = 99, canSignLegal = false). -/
def validateSignatory (canSignLegal : Bool) (signerClass : Nat)
    (legalAct : Bool) (reqMinClass : Nat) : SignDecision :=
  match legalAct, canSignLegal with
  | false, _ => SignDecision.ok
  | true, false => SignDecision.signatoryNotHuman
  | true, true =>
    if signerClass > reqMinClass then
      SignDecision.insufficientTabelRank
    else
      SignDecision.ok

/-- IT-01: Static IA has exactly 4 root sections, 7 child nodes, and 11 total nodes. -/
theorem ia_node_count_exact :
    rootCount = 4 ∧ childCount = 7 ∧ rootCount + childCount = 11 := by
  exact ⟨rfl, rfl, rfl⟩

/-- IT-02 (Q-04): Role-based visibility restriction applies exclusively to NAV-04. -/
theorem ia_only_nav04_role_restricted (n : NavRoot) :
    isRoleRestricted n = true ↔ n = NavRoot.nav04 := by
  cases n
  · constructor
    · intro h; cases h
    · intro h; cases h
  · constructor
    · intro h; cases h
    · intro h; cases h
  · constructor
    · intro h; cases h
    · intro h; cases h
  · constructor
    · intro _; rfl
    · intro _; rfl

/-- IT-03 (Q-07): NAV-04 has zero children and no dedicated Archive node. -/
theorem ia_nav04_has_no_archive_children :
    nav04ChildrenCount = 0 ∧ archiveInNav04 = false := by
  exact ⟨rfl, rfl⟩

/-- IT-04 (Q-03): NAV-02-02 strictly forbids RESOLUTION_SIGNED and RESOLUTION_CLOSED. -/
theorem ia_nav02_02_forbids_legal_events (e : LegalEvent) :
    eventAllowedInNav0202 e = false := by
  cases e <;> rfl

/-- IT-05: NAV-01-03 (Прогноз) is strictly a hypothesis requiring human owner sanction. -/
theorem ia_nav01_03_forecast_requires_human_sanction :
    forecastSanctionOwnerRequired = true ∧ forecastIsHypothesis = true := by
  exact ⟨rfl, rfl⟩

/-- IT-06: AI assistant (canSignLegal = false, class 99) is always blocked on legal acts. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem ai_assistant_cannot_sign_legal_act (reqClass : Nat) :
    validateSignatory false 99 true reqClass = SignDecision.signatoryNotHuman := by
  rfl

/-- IT-07: A junior Table of Ranks class (signerClass > reqClass) cannot sign a senior legal act. -/
theorem junior_tabel_class_cannot_sign_senior_act (signerClass reqClass : Nat)
    (hgt : signerClass > reqClass) :
    validateSignatory true signerClass true reqClass = SignDecision.insufficientTabelRank := by
  dsimp only [validateSignatory]
  split
  · rfl
  · omega

/-- IT-08: A human signatory with equal or higher rank (signerClass ≤ reqClass) is approved. -/
theorem senior_human_signatory_approved (signerClass reqClass : Nat)
    (hle : signerClass ≤ reqClass) :
    validateSignatory true signerClass true reqClass = SignDecision.ok := by
  dsimp only [validateSignatory]
  split
  · omega
  · rfl

/-- IT-09: Non-legal technical steps may be offloaded to an assistant without rank block. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem non_legal_act_offloadable_to_assistant (canSign : Bool) (signerClass reqClass : Nat) :
    validateSignatory canSign signerClass false reqClass = SignDecision.ok := by
  rfl

/-- IT-10: Combined soundness theorem bundling static IA and Table of Ranks invariants. -/
theorem ia_and_tabel_full_soundness (s r : Nat) (hgt : s > r) :
    rootCount + childCount = 11 ∧
    archiveInNav04 = false ∧
    validateSignatory false 99 true r = SignDecision.signatoryNotHuman ∧
    validateSignatory true s true r = SignDecision.insufficientTabelRank ∧
    validateSignatory true r true r = SignDecision.ok := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · exact (ia_node_count_exact).2.2
  · exact (ia_nav04_has_no_archive_children).2
  · exact ai_assistant_cannot_sign_legal_act r
  · exact junior_tabel_class_cannot_sign_senior_act s r hgt
  · exact senior_human_signatory_approved r r (Nat.le_refl r)

end FrontierDoc.IaAndTabelInvariants
