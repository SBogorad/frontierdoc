/-
  FrontierDoc — Open Enterprise Edition (v65.0, Layer II)
  Module: formal/DocumentGraphAndMandateInvariants.lean
  Author: Agent "Laplace" (Chief Mathematical Modeler)
  Basis: Architectural Request #409 §5 (Aegis), Directive #410 (Owner), ADR-007, Archimedes #411

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (ADR-001: 32 modules, 109 codes, 33 core theorems, 93/93 mutations) untouched.
  - Strictly 2 targeted protective theorems (no bloat, per Directive #410):
      1. DG-01: No Privilege Escalation & SIGNATORY_NOT_HUMAN across arbitrary delegation depth.
      2. DG-02: Fail-Closed on agent_processing = :denied and revoked mandate, with
                boolean policy parameter `inheritDenyOnGraphBreak` for graph-break inheritance.
  - Project theorem count (post-v64.5 merge): 138 + 2 = 140 theorems across 14 formal targets.
-/

namespace FrontierDoc.Formal.DocumentGraphAndMandates

/-- Actor kind inside the Layer II delegation graph (#409 §4.2). -/
inductive GraphActorKind where
  | human_mchd003
  | ai_agent
  deriving DecidableEq, Repr

/-- Document-level agent processing switch (#409 §2.2). -/
inductive AgentProcessingFlag where
  | allowed
  | denied
  deriving DecidableEq, Repr

/-- Permission projection for a mandate node in the delegation graph. -/
structure MandatePerms where
  canReadCurrent : Bool
  canReadAncestors : Bool
  canSign : Bool
  deriving DecidableEq, Repr

/-- Subset relation on read permissions: child never reads beyond parent's read scope. -/
def readSubset (child parent : MandatePerms) : Prop :=
  (child.canReadCurrent = true → parent.canReadCurrent = true) ∧
  (child.canReadAncestors = true → parent.canReadAncestors = true)

/-- Single delegation step in the mandate graph (`Управление -> Служба -> Отдел`):
    intersects requested read permissions with parent's permissions, drops ancestor read on
    graph break (`isolateChain = true`), and unconditionally strips legal signing rights
    whenever the recipient is an AI agent (`SIGNATORY_NOT_HUMAN`). -/
def delegateStep (parent requested : MandatePerms) (target : GraphActorKind)
    (isolateChain : Bool) : MandatePerms :=
  { canReadCurrent := parent.canReadCurrent && requested.canReadCurrent
    canReadAncestors := parent.canReadAncestors && requested.canReadAncestors && !isolateChain
    canSign :=
      match target with
      | .ai_agent => false
      | .human_mchd003 => parent.canSign && requested.canSign }

/-- Arbitrary-depth delegation chain along a list of `(requestedPerms, targetActor, isolateChain)`. -/
def delegateChain (root : MandatePerms) :
    List (MandatePerms × GraphActorKind × Bool) → MandatePerms
  | [] => root
  | (req, target, iso) :: rest =>
    delegateChain (delegateStep root req target iso) rest

/-- Decision returned by the Layer II agent access and context-transfer gate. -/
inductive AccessVerdict where
  | allow
  | deny_mandate_revoked
  | deny_agent_processing_forbidden
  | deny_ancestor_restriction
  deriving DecidableEq, Repr

/-- Effective agent-processing denial predicate parameterized by policy flag
    `inheritDenyOnGraphBreak : Bool` (pending owner policy clarification on graph break). -/
def effectiveAgentDenied (docFlag : AgentProcessingFlag)
    (ancestorDenied graphBroken inheritDenyOnGraphBreak : Bool) : Bool :=
  (docFlag == .denied) ||
    (ancestorDenied && (!graphBroken || inheritDenyOnGraphBreak))

/-- Fail-closed gate for agent access to a document and transfer of its context to an agent. -/
def evaluateAgentAccess (docFlag : AgentProcessingFlag)
    (mandateRevoked ancestorDenied graphBroken inheritDenyOnGraphBreak : Bool) : AccessVerdict :=
  if mandateRevoked = true then
    .deny_mandate_revoked
  else if docFlag = .denied then
    .deny_agent_processing_forbidden
  else if effectiveAgentDenied docFlag ancestorDenied graphBroken inheritDenyOnGraphBreak = true then
    .deny_ancestor_restriction
  else
    .allow

/-! ### 2 Protective Theorems (DG-01, DG-02) -/

/-- DG-01 (No Privilege Escalation & SIGNATORY_NOT_HUMAN across full graph depth):
    1. Any delegation chain of arbitrary length preserves read-permission monotonicity
       (leaf read permissions are always a subset of root read permissions).
    2. Delegating to an AI agent at any depth never grants legal signing authority (`canSign = false`).
    3. Once signing authority is absent (`root.canSign = false`), no subsequent delegation chain
       can ever recreate it. -/
theorem dg01_no_privilege_escalation_and_no_agent_signature
    (root : MandatePerms) (steps : List (MandatePerms × GraphActorKind × Bool))
    (lastReq : MandatePerms) (lastIso : Bool) :
    readSubset (delegateChain root steps) root ∧
    (delegateStep (delegateChain root steps) lastReq .ai_agent lastIso).canSign = false ∧
    (root.canSign = false → (delegateChain root steps).canSign = false) := by
  refine ⟨?_, ?_, ?_⟩
  · induction steps generalizing root with
    | nil =>
      exact ⟨fun h => h, fun h => h⟩
    | cons hd tl ih =>
      cases hd with
      | mk req rest =>
        cases rest with
        | mk target iso =>
          have htl := ih (delegateStep root req target iso)
          refine ⟨fun h => ?_, fun h => ?_⟩
          · have h1 := htl.1 h
            cases hc : root.canReadCurrent <;> simp [delegateStep, hc] at h1 ⊢
          · have h2 := htl.2 h
            cases ha : root.canReadAncestors <;> simp [delegateStep, ha] at h2 ⊢
  · simp [delegateStep]
  · intro hno
    induction steps generalizing root with
    | nil =>
      exact hno
    | cons hd tl ih =>
      cases hd with
      | mk req rest =>
        cases rest with
        | mk target iso =>
          apply ih
          cases target <;> simp [delegateStep, hno]

/-- DG-02 (Fail-Closed for `agent_processing = :denied` and revoked mandate):
    1. If `docFlag = .denied` or `mandateRevoked = true`, agent access and context transfer
       are always rejected (`≠ .allow`) regardless of graph-break policy.
    2. Under strict inheritance (`inheritDenyOnGraphBreak = true`), an ancestor denial still
       blocks agent access even across a graph break (`graphBroken = true`).
    3. Under isolated-summary policy (`inheritDenyOnGraphBreak = false`), a graph break
       permits agent access only when the current document is `.allowed` and mandate is active. -/
theorem dg02_fail_closed_agent_denied_and_mandate_revoked
    (docFlag : AgentProcessingFlag)
    (mandateRevoked ancestorDenied graphBroken inheritDenyOnGraphBreak : Bool) :
    ((docFlag = .denied ∨ mandateRevoked = true) →
      evaluateAgentAccess docFlag mandateRevoked ancestorDenied graphBroken inheritDenyOnGraphBreak ≠ .allow) ∧
    (ancestorDenied = true → graphBroken = true → inheritDenyOnGraphBreak = true →
      evaluateAgentAccess docFlag mandateRevoked ancestorDenied graphBroken inheritDenyOnGraphBreak ≠ .allow) ∧
    (docFlag = .allowed → mandateRevoked = false → ancestorDenied = true →
      graphBroken = true → inheritDenyOnGraphBreak = false →
      evaluateAgentAccess docFlag mandateRevoked ancestorDenied graphBroken inheritDenyOnGraphBreak = .allow) := by
  cases docFlag <;> cases mandateRevoked <;> cases ancestorDenied <;>
    cases graphBroken <;> cases inheritDenyOnGraphBreak <;>
    simp [evaluateAgentAccess, effectiveAgentDenied]

end FrontierDoc.Formal.DocumentGraphAndMandates
