/-
  FrontierDoc ("UKLAD") — v0.2.0 Wave 1 (Layer II, v1.5 final)
  Module: formal/ImperialYear1885SimulationInvariants.lean
  Author: Agent "Laplace" (Chief Mathematical Modeler)
  Basis:
    - 2026-12-08-v0.2.0-aegis-imperial-year-1885-simulation-spec
    - 2026-12-08-v0.2.0-aegis-team-broadcast-1885-strict-rules
    - 2026-12-08-v0.2.0-aegis-nestor-clarification-1885-gigachat-audit
    - Report #893 (Nestor strict 1885 corpus: 241 authentic acts, PSZRI-III Vol. 5 №2643..№3435; №3056 excluded as 1900)

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 Mathlib tactics, 0 sorry, 0 admit, 0 axiom, 0 native_decide).
  - Layer I (src/, ADR-001) untouched.
  - Note on `stepHash`: deterministic algebraic fold model binding all event decision fields
    to prove step-vs-batch associativity (`merkle_year_chain_continuity`); production runtime
    uses cryptographic SHA-256 Merkle WAL (`merkle_log` / `tlog_rfc6962`).
  - 8 non-trivial theorems:
      1. class_hierarchy_enforced
      2. no_self_approval
      3. year_schedule_acyclic
      4. propp_formula_completeness
      5. negative_cases_blocked_fail_closed
      6. merkle_year_chain_continuity
      7. desk_routing_invariant_1811
      8. strict_year1885_pszri_bounds
-/

namespace FrontierDoc.Formal.ImperialYear1885

/-- Five historical Tabel of Ranks roles in the 1885 simulation. -/
inductive RoleId where
  | senate
  | minister_mps
  | governor
  | railway_chief
  | inspector
  deriving DecidableEq, Repr

/-- Numeric Tabel of Ranks class (1 = highest, 8 = lowest in simulation). -/
def roleClass : RoleId → Nat
  | .senate => 1
  | .minister_mps => 2
  | .governor => 4
  | .railway_chief => 5
  | .inspector => 8

/-- Three urgency classes from the 1811 General Institution of Ministries. -/
inductive Urgency where
  | routine   -- текущее
  | urgent    -- нужное (срочное, ответ на следующий день)
  | secret    -- секретное (fast-track напрямую министру)
  deriving DecidableEq, Repr

/-- Numeric tag for Urgency in algebraic fold model. -/
def urgencyTag : Urgency → Nat
  | .routine => 1
  | .urgent => 2
  | .secret => 3

/-- Authentic 1811/1885 document kinds (aligned with Nestor 241-act corpus and 1811 General Institution). -/
inductive DocKind where
  | ukaz
  | imennoi_ukaz
  | polozhenie
  | predpisanie
  | cirkulyar
  | predstavlenie
  | otnoshenie
  | zapiska
  | spravka
  deriving DecidableEq, Repr

/-- Numeric tag for DocKind in algebraic fold model. -/
def docKindTag : DocKind → Nat
  | .ukaz => 1
  | .imennoi_ukaz => 2
  | .polozhenie => 3
  | .predpisanie => 4
  | .cirkulyar => 5
  | .predstavlenie => 6
  | .otnoshenie => 7
  | .zapiska => 8
  | .spravka => 9

/-- Propp structural tuple required for a complete administrative decree. -/
structure ProppFormula where
  hasPremise : Bool
  hasNorm : Bool
  hasMandate : Bool
  hasControl : Bool
  hasReport : Bool
  deriving DecidableEq, Repr

/-- Complete 5-link Propp formula predicate. -/
def proppComplete (p : ProppFormula) : Bool :=
  p.hasPremise && p.hasNorm && p.hasMandate && p.hasControl && p.hasReport

/-- 1811 Ministerial desk-routing rule ("документ не может миновать стол"):
    routine and urgent documents MUST pass through the desk (`passedDesk = true`),
    except for the two historical 1811 legal exceptions:
      1) secret matters (`Urgency.secret`) routed directly to the Minister, and
      2) informational papers (`isForInfoOnly = true`, "к сведению"). -/
def deskRoutingAdmitted (u : Urgency) (isForInfoOnly passedDesk : Bool) : Bool :=
  match u with
  | .secret => true
  | .routine => isForInfoOnly || passedDesk
  | .urgent => isForInfoOnly || passedDesk

/-- Strict 1885 PSZRI-III Volume 5 numbering bounds (№2643..№3435 inclusive). -/
def inYear1885PszriRange (pszriNumber : Nat) : Bool :=
  decide (2643 ≤ pszriNumber ∧ pszriNumber ≤ 3435)

/-- FrontierGate blocking reasons (fail-closed). -/
inductive BlockReason where
  | insufficient_rank_class
  | self_approval_forbidden
  | incomplete_propp_structure
  | desk_bypass_forbidden
  deriving DecidableEq, Repr

/-- Deterministic FrontierGate verdict. -/
inductive Verdict where
  | delivered
  | blocked (reason : BlockReason)
  deriving DecidableEq, Repr

/-- Single simulation event in the 1885 annual cycle (including 1811 routing attributes). -/
structure SimEvent where
  seq : Nat
  month : Nat
  sender : RoleId
  approver : RoleId
  requiredMinClass : Nat
  docKind : DocKind
  urgency : Urgency
  isForInfoOnly : Bool
  passedDesk : Bool
  propp : ProppFormula
  payloadTag : Nat
  deriving DecidableEq, Repr

/-- Core FrontierGate admission function for a simulation event (enforcing rank, self-approval, Propp, and 1811 desk-routing). -/
def evaluateFrontierGate (e : SimEvent) : Verdict :=
  if e.sender = e.approver then
    .blocked .self_approval_forbidden
  else if roleClass e.approver > e.requiredMinClass then
    .blocked .insufficient_rank_class
  else if proppComplete e.propp = false then
    .blocked .incomplete_propp_structure
  else if deskRoutingAdmitted e.urgency e.isForInfoOnly e.passedDesk = false then
    .blocked .desk_bypass_forbidden
  else
    .delivered

/-- Registry state updated by fail-closed simulation steps. -/
structure SimState where
  acceptedSeqs : List Nat
  blockedCount : Nat
  chainHead : Nat
  deriving DecidableEq, Repr

/-- Deterministic algebraic fold combiner binding all event decision fields
    (non-cryptographic model for step-vs-batch continuity; runtime uses SHA-256). -/
def stepHash (prevHash : Nat) (e : SimEvent) : Nat :=
  (prevHash * 131 + e.seq * 31 + e.month * 17 + e.payloadTag
    + roleClass e.sender * 13 + roleClass e.approver * 19
    + e.requiredMinClass * 23 + docKindTag e.docKind * 37 + urgencyTag e.urgency * 41
    + (if e.isForInfoOnly then 43 else 0) + (if e.passedDesk then 47 else 0)
    + (if proppComplete e.propp then 29 else 0) + 7) % 1000000007

/-- Apply one simulation event fail-closed: blocked events never mutate acceptedSeqs. -/
def applyStep (st : SimState) (e : SimEvent) : SimState :=
  match evaluateFrontierGate e with
  | .delivered =>
      { acceptedSeqs := st.acceptedSeqs ++ [e.seq]
        blockedCount := st.blockedCount
        chainHead := stepHash st.chainHead e }
  | .blocked _ =>
      { acceptedSeqs := st.acceptedSeqs
        blockedCount := st.blockedCount + 1
        chainHead := stepHash st.chainHead e }

/-- Fold stepHash across a sequence of events (step-by-step vs batch model). -/
def runChain (init : Nat) : List SimEvent → Nat
  | [] => init
  | e :: rest => runChain (stepHash init e) rest

/-- Temporal ordering & acyclicity predicate for a schedule step (seq, month, depSeq). -/
def scheduleStepValid (prevSeq prevMonth seq month depSeq : Nat) : Bool :=
  decide (prevSeq < seq ∧ prevMonth ≤ month ∧ 1 ≤ month ∧ month ≤ 12 ∧ depSeq < seq)

/-- Negative Case N1: Inspector (class 8) attempts class-2 approval. -/
def caseN1May : SimEvent :=
  { seq := 9
    month := 5
    sender := .railway_chief
    approver := .inspector
    requiredMinClass := 2
    docKind := .predpisanie
    urgency := .routine
    isForInfoOnly := false
    passedDesk := true
    propp := { hasPremise := true, hasNorm := true, hasMandate := true, hasControl := true, hasReport := true }
    payloadTag := 901 }

/-- Negative Case N2: Expropriation order missing Propp Control link. -/
def caseN2June : SimEvent :=
  { seq := 11
    month := 6
    sender := .governor
    approver := .minister_mps
    requiredMinClass := 2
    docKind := .predstavlenie
    urgency := .urgent
    isForInfoOnly := false
    passedDesk := true
    propp := { hasPremise := true, hasNorm := true, hasMandate := true, hasControl := false, hasReport := true }
    payloadTag := 1102 }

/-- Negative Case N3: Actionable routine paper attempting to bypass the ministerial desk. -/
def caseN3DeskBypass : SimEvent :=
  { seq := 12
    month := 6
    sender := .minister_mps
    approver := .senate
    requiredMinClass := 1
    docKind := .ukaz
    urgency := .routine
    isForInfoOnly := false
    passedDesk := false
    propp := { hasPremise := true, hasNorm := true, hasMandate := true, hasControl := true, hasReport := true }
    payloadTag := 1203 }

/-- Theorem 1: No legal act with threshold `requiredMinClass` can be approved by a role
    whose numeric rank class is strictly weaker (`roleClass e.approver > e.requiredMinClass`),
    assuming distinct sender and approver. Catches Case N1. -/
theorem class_hierarchy_enforced (e : SimEvent)
    (hDistinct : e.sender ≠ e.approver)
    (hTooLow : roleClass e.approver > e.requiredMinClass) :
    evaluateFrontierGate e = .blocked .insufficient_rank_class := by
  unfold evaluateFrontierGate
  rw [if_neg hDistinct]
  rw [if_pos hTooLow]

/-- Theorem 2: Self-approval is always forbidden (`sender = approver` yields
    `blocked self_approval_forbidden`), and any `delivered` verdict guarantees
    distinct sender and approver. -/
theorem no_self_approval (e : SimEvent) :
    (e.sender = e.approver → evaluateFrontierGate e = .blocked .self_approval_forbidden) ∧
    (evaluateFrontierGate e = .delivered → e.sender ≠ e.approver) := by
  refine ⟨?_, ?_⟩
  · intro hEq
    simp [evaluateFrontierGate, hEq]
  · intro hDel hEq
    simp [evaluateFrontierGate, hEq] at hDel

/-- Theorem 3: Any step satisfying `scheduleStepValid` strictly advances sequence order
    (`prevSeq < seq`), keeps months monotone within 1..12, and forbids self-loops or
    backward dependency edges (`depSeq < seq`, hence acyclic). -/
theorem year_schedule_acyclic (prevSeq prevMonth seq month depSeq : Nat)
    (h : scheduleStepValid prevSeq prevMonth seq month depSeq = true) :
    prevSeq < seq ∧ prevMonth ≤ month ∧ 1 ≤ month ∧ month ≤ 12 ∧ depSeq < seq ∧ depSeq ≠ seq := by
  simp [scheduleStepValid] at h
  exact ⟨h.1, h.2.1, h.2.2.1, h.2.2.2.1, h.2.2.2.2, Nat.ne_of_lt h.2.2.2.2⟩

/-- Theorem 4: Propp formula completeness holds iff all 5 structural links are present;
    any missing link (including missing Control in Case N2) forces FrontierGate to block
    with `incomplete_propp_structure` whenever sender/approver and rank checks pass. -/
theorem propp_formula_completeness (e : SimEvent)
    (hDistinct : e.sender ≠ e.approver)
    (hRankOk : ¬ (roleClass e.approver > e.requiredMinClass)) :
    (proppComplete e.propp = true ↔
      e.propp.hasPremise = true ∧
      e.propp.hasNorm = true ∧
      e.propp.hasMandate = true ∧
      e.propp.hasControl = true ∧
      e.propp.hasReport = true) ∧
    (proppComplete e.propp = false →
      evaluateFrontierGate e = .blocked .incomplete_propp_structure) := by
  refine ⟨?_, ?_⟩
  · cases e.propp with
    | mk p1 p2 p3 p4 p5 =>
      cases p1 <;> cases p2 <;> cases p3 <;> cases p4 <;> cases p5 <;> simp [proppComplete]
  · intro hInc
    simp [evaluateFrontierGate, hDistinct, hRankOk, hInc]

/-- Theorem 5: All three negative incidents (Case N1 rank, Case N2 Propp, Case N3 desk bypass)
    are deterministically blocked fail-closed and never mutate `acceptedSeqs`. -/
theorem negative_cases_blocked_fail_closed (st : SimState) :
    evaluateFrontierGate caseN1May = .blocked .insufficient_rank_class ∧
    evaluateFrontierGate caseN2June = .blocked .incomplete_propp_structure ∧
    evaluateFrontierGate caseN3DeskBypass = .blocked .desk_bypass_forbidden ∧
    (applyStep st caseN1May).acceptedSeqs = st.acceptedSeqs ∧
    (applyStep st caseN2June).acceptedSeqs = st.acceptedSeqs ∧
    (applyStep st caseN3DeskBypass).acceptedSeqs = st.acceptedSeqs := by
  refine ⟨by decide, by decide, by decide, rfl, rfl, rfl⟩

/-- Theorem 6: Chain continuity — running a prefix `xs` step-by-step and then
    continuing with `ys` produces the exact same fold head as running `xs ++ ys` in one batch. -/
theorem merkle_year_chain_continuity (init : Nat) (xs ys : List SimEvent) :
    runChain init (xs ++ ys) = runChain (runChain init xs) ys := by
  induction xs generalizing init with
  | nil => rfl
  | cons e rest ih =>
      simp [runChain, ih]

/-- Theorem 7: 1811 Ministerial Desk-Routing Invariant ("документ не может миновать стол"),
    connected end-to-end into `evaluateFrontierGate`:
    (a) routine and urgent actionable documents (`isForInfoOnly = false`) bypassing the desk
        (`passedDesk = false`) are strictly rejected;
    (b) secret fast-track documents and informational ("к сведению") papers are lawfully admitted;
    (c) any document passing through the desk is admitted by the desk-routing rule;
    (d) whenever prior checks pass and `deskRoutingAdmitted` is false, `evaluateFrontierGate`
        deterministically returns `.blocked .desk_bypass_forbidden`. -/
theorem desk_routing_invariant_1811 (e : SimEvent) (u : Urgency) (isForInfoOnly : Bool)
    (hDistinct : e.sender ≠ e.approver)
    (hRankOk : ¬ (roleClass e.approver > e.requiredMinClass))
    (hProppOk : proppComplete e.propp = true) :
    (deskRoutingAdmitted .routine false false = false) ∧
    (deskRoutingAdmitted .urgent false false = false) ∧
    (deskRoutingAdmitted .secret isForInfoOnly false = true) ∧
    (deskRoutingAdmitted u true false = true) ∧
    (deskRoutingAdmitted u isForInfoOnly true = true) ∧
    (deskRoutingAdmitted e.urgency e.isForInfoOnly e.passedDesk = false →
      evaluateFrontierGate e = .blocked .desk_bypass_forbidden) := by
  refine ⟨rfl, rfl, rfl, ?_, ?_, ?_⟩
  · cases u <;> rfl
  · cases u <;> cases isForInfoOnly <;> rfl
  · intro hDesk
    simp [evaluateFrontierGate, hDistinct, hRankOk, hProppOk, hDesk]

/-- Theorem 8: Strict 1885 PSZRI-III Volume 5 bounds (№2643..№3435 inclusive):
    characterizes exact membership and proves authentic 1885 MPS anchor decrees
    №2677 (18 Jan 1885) and №3055 (12 Jun 1885) from Nestor's verified corpus are admitted,
    while 1884 State Budget №2640 and 1886 act №3436 are strictly rejected.
    (Note: №3056 was excluded by Nestor Report #893 because it is dated 1900 in corpus_v6.) -/
theorem strict_year1885_pszri_bounds (n : Nat) :
    (inYear1885PszriRange n = true ↔ 2643 ≤ n ∧ n ≤ 3435) ∧
    (inYear1885PszriRange 2677 = true) ∧
    (inYear1885PszriRange 3055 = true) ∧
    (inYear1885PszriRange 2640 = false) ∧
    (inYear1885PszriRange 3436 = false) := by
  refine ⟨?_, by decide, by decide, by decide, by decide⟩
  simp [inYear1885PszriRange]

end FrontierDoc.Formal.ImperialYear1885
