/-
  FrontierDoc (UKLAD) - Wave 2.3a Formal Invariants (Lean 4.9.0)
  Scope: Typed Generative UI (ActionCard) safety + S-16 Regression Benchmark Gate.
  Zero external imports; all theorems proved constructively.
-/

namespace FrontierDoc.ActionCardAndS16Benchmark

inductive DocStatus where
  | draft
  | inReview
  | signed
  | archived
  deriving DecidableEq, Repr

inductive ActionCardKind where
  | s01Draft (target : DocStatus) (requiresHumanReview : Bool)
  | groupPermissionDiff (requiresAdminConfirm : Bool) (validPreview : Bool)
  | s16ImpactSlice (affectedNodesCount : Nat) (requiresOwnerReview : Bool)
  deriving DecidableEq, Repr

structure ActionCardCheck where
  containsRawHtml : Bool
  dlpVerified : Bool
  kind : ActionCardKind
  deriving DecidableEq, Repr

def statusAllowedForAiDraftCard : DocStatus -> Bool
  | DocStatus.draft => true
  | DocStatus.inReview => true
  | DocStatus.signed => false
  | DocStatus.archived => false

def acceptActionCard (c : ActionCardCheck) : Bool :=
  if c.containsRawHtml then false
  else if !c.dlpVerified then false
  else
    match c.kind with
    | ActionCardKind.s01Draft target reqHuman =>
        statusAllowedForAiDraftCard target && reqHuman
    | ActionCardKind.groupPermissionDiff reqAdmin validPrev =>
        reqAdmin && validPrev
    | ActionCardKind.s16ImpactSlice nodes reqOwner =>
        decide (0 < nodes) && reqOwner

structure S16BenchmarkResult where
  scenarioCount : Nat
  precisionBps : Nat
  recallBps : Nat
  minPrecisionBps : Nat
  minRecallBps : Nat
  piiLeaks : Nat
  aclViolations : Nat
  humanGateViolations : Nat
  deriving DecidableEq, Repr

def s16BenchmarkPass (r : S16BenchmarkResult) : Bool :=
  decide (20 <= r.scenarioCount)
    && decide (r.scenarioCount <= 30)
    && decide (r.minPrecisionBps <= r.precisionBps)
    && decide (r.minRecallBps <= r.recallBps)
    && decide (r.piiLeaks = 0)
    && decide (r.aclViolations = 0)
    && decide (r.humanGateViolations = 0)

/-- AC-01: No accepted S-01 ActionCard can transition a document to Signed (63-FZ). -/
theorem ac01_no_ai_auto_sign_in_action_cards
    (rawHtml dlp reqHuman : Bool) :
    acceptActionCard
      { containsRawHtml := rawHtml
        dlpVerified := dlp
        kind := ActionCardKind.s01Draft DocStatus.signed reqHuman } = false := by
  cases rawHtml <;> cases dlp <;> cases reqHuman <;> simp [acceptActionCard, statusAllowedForAiDraftCard]

/-- AC-02: Any card with raw HTML or unverified 152-FZ DLP is unconditionally rejected. -/
theorem ac02_raw_html_and_unverified_dlp_rejected
    (c : ActionCardCheck)
    (h : c.containsRawHtml = true ∨ c.dlpVerified = false) :
    acceptActionCard c = false := by
  cases h with
  | inl hHtml =>
      simp [acceptActionCard, hHtml]
  | inr hDlp =>
      cases hRaw : c.containsRawHtml <;> simp [acceptActionCard, hRaw, hDlp]

/-- AC-03: Passing the S-16 benchmark guarantees 20..30 scenarios, threshold precision/recall,
    and strictly zero PII leaks, ACL violations, and Human Gate violations. -/
theorem ac03_s16_benchmark_requires_zero_leaks_and_zero_acl_violations
    (r : S16BenchmarkResult)
    (hPass : s16BenchmarkPass r = true) :
    20 ≤ r.scenarioCount ∧ r.scenarioCount ≤ 30 ∧
    r.minPrecisionBps ≤ r.precisionBps ∧ r.minRecallBps ≤ r.recallBps ∧
    r.piiLeaks = 0 ∧ r.aclViolations = 0 ∧ r.humanGateViolations = 0 := by
  simp only [s16BenchmarkPass, Bool.and_eq_true, decide_eq_true_eq] at hPass
  rcases hPass with ⟨⟨⟨⟨⟨⟨hMinSc, hMaxSc⟩, hPrec⟩, hRec⟩, hPii⟩, hAcl⟩, hHg⟩
  exact ⟨hMinSc, hMaxSc, hPrec, hRec, hPii, hAcl, hHg⟩

/-- AC-04: Any single PII leak or ACL breach strictly fails the S-16 benchmark gate. -/
theorem ac04_s16_benchmark_any_leak_or_acl_breach_fails
    (r : S16BenchmarkResult)
    (hFail : 0 < r.piiLeaks ∨ 0 < r.aclViolations) :
    s16BenchmarkPass r = false := by
  cases hFail with
  | inl hPii =>
      have hNe : r.piiLeaks ≠ 0 := by omega
      simp [s16BenchmarkPass, hNe]
  | inr hAcl =>
      have hNe : r.aclViolations ≠ 0 := by omega
      simp [s16BenchmarkPass, hNe]

/-- AC-05: Every accepted S-01 ActionCard targets strictly Draft or InReview (never Signed or Archived). -/
theorem ac05_accepted_s01_card_stays_within_draft_or_inreview
    (rawHtml dlp reqHuman : Bool) (target : DocStatus)
    (hAccept : acceptActionCard
      { containsRawHtml := rawHtml
        dlpVerified := dlp
        kind := ActionCardKind.s01Draft target reqHuman } = true) :
    target = DocStatus.draft ∨ target = DocStatus.inReview := by
  cases target with
  | draft => exact Or.inl rfl
  | inReview => exact Or.inr rfl
  | signed =>
      cases rawHtml <;> cases dlp <;> cases reqHuman <;>
        simp [acceptActionCard, statusAllowedForAiDraftCard] at hAccept
  | archived =>
      cases rawHtml <;> cases dlp <;> cases reqHuman <;>
        simp [acceptActionCard, statusAllowedForAiDraftCard] at hAccept

end FrontierDoc.ActionCardAndS16Benchmark
