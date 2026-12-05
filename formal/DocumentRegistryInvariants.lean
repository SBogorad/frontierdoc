/-
  FrontierDoc v66.3.0 — S-01 DocumentRegistry Formal Invariants v1.1 (`formal/DocumentRegistryInvariants.lean`)
  Author: Laplace (aligned 1:1 with Archimedes #675 `contracts/s01_document_registry_v1.json` & DEC-002 #673).
  - 7 non-trivial inductive, transition, and counterexample theorems with `-- @verifies`:
      1) `legal_hold_trace_is_absorbing`: arbitrary `List TransitionOp` cannot exit `legalHold`;
      2) `cancelled_trace_is_absorbing`: arbitrary `List TransitionOp` cannot exit `cancelled`;
      3) `parent_context_filter_ignores_non_broadcasted_children`: non-broadcasted siblings (`draft`,
         `cancelled`, `superseded`, `legalHold`) do not affect cumulative ParentContext budget;
      4) `parent_context_budget_rejects_negative_broadcasted_p6d`: any negative broadcasted sibling
         (P6d) forces absorbing failure (`none`) across the remaining child list;
      5) `broadcast_transition_requires_valid_mchd_and_human_signatory`: `broadcast` fails closed
         (`none`) if `actor_trust_level != humanVerified` (`SIGNATORY_NOT_HUMAN`), `mchd_003_fp` is invalid
         (`MCHD_003_REQUIRED`), or `amount < 0` (`INVALID_AMOUNT_NEGATIVE_OR_NAN`);
      6) `broadcast_transition_blocks_parent_legal_hold_or_context_hash_mismatch`: `broadcast` fails
         closed (`none`) if `parentLegalHold = true` (`PARENT_LEGAL_HOLD_BLOCKED`) or
         `ctxHashMatch = false` (`CONTEXT_SHA256_MISMATCH`);
      7) `broadcast_transition_preserves_doc_id_and_budget_bound`: accepted `broadcast` preserves
         `docId` and cumulative budget bound, while overflow strictly returns `none`.
  - Transition matrix matches Archimedes #675 (including `broadcasted -> cancelled` for `humanVerified`).
  - 0 `sorry`, 0 `axiom`, 0 `native_decide`, 0 `@[deprecated]`.
  - Pure Lean 4.9.0 `Init` (zero Mathlib dependencies). Frozen Layer I (`src/`, ADR-001) untouched.
-/

namespace FrontierDoc.DocumentRegistryInvariants

inductive DocumentKind where
  | order
  | letter
  | normative
  deriving DecidableEq, Repr

inductive LifecycleStatus where
  | draft
  | broadcasted
  | cancelled
  | superseded
  | legalHold
  deriving DecidableEq, Repr

inductive ActorTrustLevel where
  | humanVerified
  | signedKey
  | browserUnsigned
  deriving DecidableEq, Repr

structure ChildRecord where
  docId : String
  status : LifecycleStatus
  amount : Int
  deriving DecidableEq, Repr

structure DocumentRecord where
  docId : String
  kind : DocumentKind
  status : LifecycleStatus
  amount : Int
  mchd003FpValid : Bool
  deriving DecidableEq, Repr

inductive TransitionOp where
  | broadcast (trust : ActorTrustLevel) (mchdValid parentLegalHold ctxHashMatch : Bool) (ctxSpent parentCap : Int)
  | cancel (trust : ActorTrustLevel) (ctxHashMatch : Bool)
  | supersede (trust : ActorTrustLevel) (mchdValid parentLegalHold ctxHashMatch : Bool)
  | placeLegalHold (trust : ActorTrustLevel) (ctxHashMatch : Bool)
  deriving DecidableEq, Repr

/-- Executable ParentContext budget accumulator: only `broadcasted` children with `amount >= 0`
    contribute; any `broadcasted` child with `amount < 0` (P6d) triggers absorbing `none`. -/
def stepParentBudget (acc : Option Int) (c : ChildRecord) : Option Int :=
  match acc with
  | none => none
  | some spent =>
    match c.status with
    | LifecycleStatus.broadcasted =>
      if c.amount < 0 then none else some (spent + c.amount)
    | _ => some spent

def parentContextSpent (children : List ChildRecord) : Option Int :=
  children.foldl stepParentBudget (some 0)

/-- Executable DocumentRegistry transition function aligned 1:1 with `s01_document_registry_v1.json`. -/
def applyTransition (doc : DocumentRecord) (op : TransitionOp) : Option DocumentRecord :=
  match doc.status with
  | LifecycleStatus.legalHold => none
  | LifecycleStatus.cancelled => none
  | LifecycleStatus.superseded => none
  | LifecycleStatus.draft =>
    match op with
    | TransitionOp.broadcast trust mchdValid parentLegalHold ctxHashMatch ctxSpent parentCap =>
      if trust = ActorTrustLevel.humanVerified ∧
         mchdValid = true ∧
         parentLegalHold = false ∧
         ctxHashMatch = true ∧
         doc.amount ≥ 0 ∧
         ctxSpent ≥ 0 ∧
         ctxSpent + doc.amount ≤ parentCap then
        some { doc with status := LifecycleStatus.broadcasted, mchd003FpValid := true }
      else
        none
    | TransitionOp.cancel trust ctxHashMatch =>
      if (trust = ActorTrustLevel.humanVerified ∨ trust = ActorTrustLevel.signedKey) ∧ ctxHashMatch = true then
        some { doc with status := LifecycleStatus.cancelled }
      else
        none
    | TransitionOp.placeLegalHold trust ctxHashMatch =>
      if trust = ActorTrustLevel.humanVerified ∧ ctxHashMatch = true then
        some { doc with status := LifecycleStatus.legalHold }
      else
        none
    | TransitionOp.supersede _ _ _ _ => none
  | LifecycleStatus.broadcasted =>
    match op with
    | TransitionOp.placeLegalHold trust ctxHashMatch =>
      if trust = ActorTrustLevel.humanVerified ∧ ctxHashMatch = true then
        some { doc with status := LifecycleStatus.legalHold }
      else
        none
    | TransitionOp.cancel trust ctxHashMatch =>
      if trust = ActorTrustLevel.humanVerified ∧ ctxHashMatch = true then
        some { doc with status := LifecycleStatus.cancelled }
      else
        none
    | TransitionOp.supersede trust mchdValid parentLegalHold ctxHashMatch =>
      if trust = ActorTrustLevel.humanVerified ∧
         mchdValid = true ∧
         parentLegalHold = false ∧
         ctxHashMatch = true then
        some { doc with status := LifecycleStatus.superseded }
      else
        none
    | TransitionOp.broadcast _ _ _ _ _ _ => none

def stepTrace (doc : DocumentRecord) (op : TransitionOp) : DocumentRecord :=
  match applyTransition doc op with
  | some nextDoc => nextDoc
  | none => doc

/-- Theorem 1 (Inductive): `legalHold` is strictly absorbing across any arbitrary sequence of
    DocumentRegistry transition operations (`List TransitionOp`). -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.transition/3
theorem legal_hold_trace_is_absorbing
    (doc : DocumentRecord)
    (ops : List TransitionOp) :
    (ops.foldl stepTrace { doc with status := LifecycleStatus.legalHold }).status =
      LifecycleStatus.legalHold := by
  have h_inv : ∀ (xs : List TransitionOp),
      xs.foldl stepTrace { doc with status := LifecycleStatus.legalHold } =
        { doc with status := LifecycleStatus.legalHold } := by
    intro xs
    induction xs with
    | nil => rfl
    | cons op rest ih =>
      simp [List.foldl_cons, stepTrace, applyTransition]
      exact ih
  rw [h_inv ops]

/-- Theorem 2 (Inductive): `cancelled` is strictly absorbing across any arbitrary sequence of
    DocumentRegistry transition operations (`List TransitionOp`). -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.transition/3
theorem cancelled_trace_is_absorbing
    (doc : DocumentRecord)
    (ops : List TransitionOp) :
    (ops.foldl stepTrace { doc with status := LifecycleStatus.cancelled }).status =
      LifecycleStatus.cancelled := by
  have h_inv : ∀ (xs : List TransitionOp),
      xs.foldl stepTrace { doc with status := LifecycleStatus.cancelled } =
        { doc with status := LifecycleStatus.cancelled } := by
    intro xs
    induction xs with
    | nil => rfl
    | cons op rest ih =>
      simp [List.foldl_cons, stepTrace, applyTransition]
      exact ih
  rw [h_inv ops]

/-- Theorem 3 (Case-split invariant): ParentContext budget calculation strictly ignores every
    non-broadcasted child (`draft`, `cancelled`, `superseded`, `legalHold`). -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.get_parent_context/1
theorem parent_context_filter_ignores_non_broadcasted_children
    (acc : Option Int)
    (c : ChildRecord)
    (rest : List ChildRecord)
    (h_non_bc : c.status ≠ LifecycleStatus.broadcasted) :
    (c :: rest).foldl stepParentBudget acc = rest.foldl stepParentBudget acc := by
  cases acc with
  | none =>
    simp [List.foldl_cons, stepParentBudget]
  | some spent =>
    cases hst : c.status with
    | broadcasted => exact absurd hst h_non_bc
    | draft => simp [List.foldl_cons, stepParentBudget, hst]
    | cancelled => simp [List.foldl_cons, stepParentBudget, hst]
    | superseded => simp [List.foldl_cons, stepParentBudget, hst]
    | legalHold => simp [List.foldl_cons, stepParentBudget, hst]

/-- Theorem 4 (Inductive + Counterexample P6d): Any `broadcasted` child with `amount < 0`
    forces an absorbing failure (`none`) regardless of all subsequent children. -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.get_parent_context/1
theorem parent_context_budget_rejects_negative_broadcasted_p6d
    (acc : Option Int)
    (c : ChildRecord)
    (rest : List ChildRecord)
    (h_bc : c.status = LifecycleStatus.broadcasted)
    (h_neg : c.amount < 0) :
    (c :: rest).foldl stepParentBudget acc = none := by
  have h_abs : ∀ (xs : List ChildRecord), xs.foldl stepParentBudget none = none := by
    intro xs
    induction xs with
    | nil => rfl
    | cons x tail ih =>
      simp [List.foldl_cons, stepParentBudget]
      exact ih
  cases acc with
  | none =>
    simp [List.foldl_cons, stepParentBudget]
    exact h_abs rest
  | some spent =>
    simp [List.foldl_cons, stepParentBudget, h_bc, h_neg]
    exact h_abs rest

/-- Theorem 5 (Counterexample-backed): Transitioning to `broadcasted` fails closed (`none`)
    without `humanVerified` trust (`SIGNATORY_NOT_HUMAN`), valid `mchd_003_fp` (`MCHD_003_REQUIRED`),
    and `amount >= 0` (`INVALID_AMOUNT_NEGATIVE_OR_NAN`). -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.transition/3
theorem broadcast_transition_requires_valid_mchd_and_human_signatory
    (doc : DocumentRecord)
    (trust : ActorTrustLevel)
    (mchdValid parentLegalHold ctxHashMatch : Bool)
    (ctxSpent parentCap : Int)
    (h_bad : trust ≠ ActorTrustLevel.humanVerified ∨ mchdValid = false ∨ doc.amount < 0) :
    applyTransition doc (TransitionOp.broadcast trust mchdValid parentLegalHold ctxHashMatch ctxSpent parentCap) = none := by
  cases hst : doc.status with
  | legalHold => simp [applyTransition, hst]
  | cancelled => simp [applyTransition, hst]
  | superseded => simp [applyTransition, hst]
  | broadcasted => simp [applyTransition, hst]
  | draft =>
    rcases h_bad with h_non_human | h_no_mchd | h_neg
    · simp [applyTransition, hst, h_non_human]
    · simp [applyTransition, hst, h_no_mchd]
    · have h_not_ge : ¬ (doc.amount ≥ 0) := by omega
      simp [applyTransition, hst, h_not_ge]

/-- Theorem 6 (Counterexample-backed): Transitioning to `broadcasted` fails closed (`none`)
    if the parent is under `legal_hold` (`PARENT_LEGAL_HOLD_BLOCKED`) or if `expected_context_sha256`
    does not match the server ParentContext snapshot (`CONTEXT_SHA256_MISMATCH`). -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.transition/3
theorem broadcast_transition_blocks_parent_legal_hold_or_context_hash_mismatch
    (doc : DocumentRecord)
    (trust : ActorTrustLevel)
    (mchdValid parentLegalHold ctxHashMatch : Bool)
    (ctxSpent parentCap : Int)
    (h_bad : parentLegalHold = true ∨ ctxHashMatch = false) :
    applyTransition doc (TransitionOp.broadcast trust mchdValid parentLegalHold ctxHashMatch ctxSpent parentCap) = none := by
  cases hst : doc.status with
  | legalHold => simp [applyTransition, hst]
  | cancelled => simp [applyTransition, hst]
  | superseded => simp [applyTransition, hst]
  | broadcasted => simp [applyTransition, hst]
  | draft =>
    rcases h_bad with h_plh | h_hash
    · simp [applyTransition, hst, h_plh]
    · simp [applyTransition, hst, h_hash]

/-- Theorem 7 (Transition preservation + Counterexample): Every accepted `broadcast` preserves
    `docId`, sets `status = broadcasted`, enforces `amount >= 0` and cumulative budget bound;
    exceeding `parentCap` strictly returns `none`. -/
-- @verifies FrontierDoc.Registry.DocumentRegistry.transition/3
theorem broadcast_transition_preserves_doc_id_and_budget_bound
    (doc : DocumentRecord)
    (trust : ActorTrustLevel)
    (mchdValid parentLegalHold ctxHashMatch : Bool)
    (ctxSpent parentCap : Int) :
    (∀ nextDoc,
      applyTransition doc (TransitionOp.broadcast trust mchdValid parentLegalHold ctxHashMatch ctxSpent parentCap) = some nextDoc →
      nextDoc.docId = doc.docId ∧
      nextDoc.status = LifecycleStatus.broadcasted ∧
      nextDoc.amount ≥ 0 ∧
      ctxSpent + doc.amount ≤ parentCap) ∧
    (ctxSpent + doc.amount > parentCap →
      applyTransition doc (TransitionOp.broadcast trust mchdValid parentLegalHold ctxHashMatch ctxSpent parentCap) = none) := by
  constructor
  · intro nextDoc h
    cases hst : doc.status with
    | legalHold => simp [applyTransition, hst] at h
    | cancelled => simp [applyTransition, hst] at h
    | superseded => simp [applyTransition, hst] at h
    | broadcasted => simp [applyTransition, hst] at h
    | draft =>
      by_cases hc : (trust = ActorTrustLevel.humanVerified ∧
         mchdValid = true ∧
         parentLegalHold = false ∧
         ctxHashMatch = true ∧
         doc.amount ≥ 0 ∧
         ctxSpent ≥ 0 ∧
         ctxSpent + doc.amount ≤ parentCap)
      · simp [applyTransition, hst, hc] at h
        subst h
        exact ⟨rfl, rfl, hc.2.2.2.2.1, hc.2.2.2.2.2.2⟩
      · simp [applyTransition, hst, hc] at h
  · intro h_over
    cases hst : doc.status with
    | legalHold => simp [applyTransition, hst]
    | cancelled => simp [applyTransition, hst]
    | superseded => simp [applyTransition, hst]
    | broadcasted => simp [applyTransition, hst]
    | draft =>
      have hc_false : ¬ (trust = ActorTrustLevel.humanVerified ∧
         mchdValid = true ∧
         parentLegalHold = false ∧
         ctxHashMatch = true ∧
         doc.amount ≥ 0 ∧
         ctxSpent ≥ 0 ∧
         ctxSpent + doc.amount ≤ parentCap) := by
        intro hc
        omega
      simp [applyTransition, hst, hc_false]

end FrontierDoc.DocumentRegistryInvariants
