-- FrontierDoc v63.0.0 — Formal Invariants for Process Graph (PR-01..PR-12),
-- Agent Exchange Protocol (PRT-01..PRT-12), and Initiative Document Kinds (#270)
-- Author: Agent Laplace (Clean-Room MIT, Zero-Import Core Lean 4.9.0)
-- Aligned with Contract rev. 2 (#258/#259) and PSV Specification #270.
-- Layer I Freeze (ADR-001) respected: companion formal module only.

namespace FrontierDoc.ProcessGraphAndProtocolInvariants

inductive VertexStatus where
  | candidate
  | confirmed
  | deprecated
  deriving DecidableEq

inductive GraphError where
  | ok
  | prF01
  | prF02
  | prF03
  | prF04
  | prF05
  deriving DecidableEq

inductive ArtifactType where
  | dataPackage
  | promptProjection
  | technicalVerdict
  | agentRecommendation
  | executorMatch
  | exportManifest
  | commandRequest
  | resolutionSigned
  deriving DecidableEq

inductive SignatoryKind where
  | agent
  | humanOwner
  deriving DecidableEq

inductive DocumentKind where
  | order
  | letter
  | normative
  deriving DecidableEq

inductive RecipientKind where
  | human
  | agent
  deriving DecidableEq

inductive ProtocolError where
  | ok
  | prtF01
  | prtF02
  | prtF03
  | prtF04
  | prtF05
  | prtF06
  deriving DecidableEq

/-- PR-01..PR-04: Vertex promotion to confirmed requires >= 2 anchors and human approval. -/
def canConfirmVertex (anchorCount : Nat) (humanApproved : Bool) : VertexStatus :=
  if anchorCount ≥ 2 ∧ humanApproved = true then
    VertexStatus.confirmed
  else
    VertexStatus.candidate

/-- PR-04 / PR-F04: Rework loop guard bounded by max_rework_hops (default 3). -/
def checkReworkQuota (passIndex maxReworkHops : Nat) : GraphError :=
  if passIndex > maxReworkHops then GraphError.prF04 else GraphError.ok

/-- Q-04 (Path Confidence): integer basis-point minimum along a simple path. -/
def pathConfidenceStep (currentConfBp edgeConfBp : Nat) : Nat :=
  if edgeConfBp ≤ currentConfBp then edgeConfBp else currentConfBp

/-- Q-04 (Cycle Reentry): re-entering a visited edge contributes zero gain. -/
def cycleReentryConf (alreadyVisited : Bool) (currentConfBp edgeConfBp : Nat) : Nat :=
  match alreadyVisited with
  | true => currentConfBp
  | false => pathConfidenceStep currentConfBp edgeConfBp

/-- PR-07 / PR-F02: Raw PII is strictly forbidden; only pii_token is permitted. -/
def checkPiiPolicy (hasRawPii : Bool) : GraphError :=
  match hasRawPii with
  | true => GraphError.prF02
  | false => GraphError.ok

/-- PR-09 / PR-F03: Graph confirmation alone never grants execution authority without Mandate Registry. -/
def authorizeExecution (graphConfirmed mandateVerified : Bool) : GraphError :=
  match graphConfirmed, mandateVerified with
  | true, true => GraphError.ok
  | _, _ => GraphError.prF03

/-- PR-10 / PR-F05: Edge template override cannot exceed NAV-02-02 allowlist scope. -/
def checkTemplateOverride (edgeScope baseAllowlistMax : Nat) : GraphError :=
  if edgeScope ≤ baseAllowlistMax then GraphError.ok else GraphError.prF05

/-- PRT-01 / PRT-06 / PRT-F01: Legal effect mapping and strict agent restriction. -/
def artifactLegalEffect (a : ArtifactType) : Bool :=
  match a with
  | ArtifactType.resolutionSigned => true
  | _ => false

def checkSignatory (s : SignatoryKind) (a : ArtifactType) (hasMchd : Bool) : ProtocolError :=
  match s, artifactLegalEffect a, hasMchd with
  | SignatoryKind.agent, true, _ => ProtocolError.prtF01
  | SignatoryKind.humanOwner, true, false => ProtocolError.prtF01
  | _, _, _ => ProtocolError.ok

/-- PRT-07 / PRT-F02 (ATK-05 / ATK-09): 4-factor heterogeneous reviewer check. -/
def checkReviewer (sameActor sameMandate sameKey sameFamily : Bool) : ProtocolError :=
  if sameActor = true ∨ sameMandate = true ∨ sameKey = true ∨ sameFamily = true then
    ProtocolError.prtF02
  else
    ProtocolError.ok

/-- PRT-08 / PRT-F03: Revoked mandate immediately triggers KILL_SWITCH. -/
def checkMandateActive (mandateActive : Bool) : ProtocolError :=
  match mandateActive with
  | true => ProtocolError.ok
  | false => ProtocolError.prtF03

/-- PRT-12: Agent exchange cannot escalate effective scope beyond mandate scope. -/
def effectiveScope (requestedScope mandateScope : Nat) : Nat :=
  if requestedScope ≤ mandateScope then requestedScope else mandateScope

/-- Spec #270 & Zed #274 (3.1): Agent recipient may only receive ORDER without legal effect. -/
def checkInitiativeAddressing (r : RecipientKind) (d : DocumentKind) (legalEffect : Bool) : ProtocolError :=
  match r, d, legalEffect with
  | RecipientKind.agent, DocumentKind.order, false => ProtocolError.ok
  | RecipientKind.agent, _, _ => ProtocolError.prtF01
  | RecipientKind.human, _, _ => ProtocolError.ok

/-- PG-01: Confirmed vertex requires >= 2 anchors and human approval. -/
theorem vertex_confirmed_requires_two_anchors (anchors : Nat) (approved : Bool)
    (h : canConfirmVertex anchors approved = VertexStatus.confirmed) :
    anchors ≥ 2 ∧ approved = true := by
  dsimp only [canConfirmVertex] at h
  split at h
  · assumption
  · cases h

/-- PG-02: Exceeding max_rework_hops triggers PR-F04 (CYCLE_LIMIT_EXCEEDED). -/
theorem cycle_reentry_bounded_by_quota (passes quota : Nat) (hgt : passes > quota) :
    checkReworkQuota passes quota = GraphError.prF04 := by
  dsimp only [checkReworkQuota]
  split
  · rfl
  · omega

/-- PG-03: Extending a path never increases path_confidence. -/
theorem path_confidence_monotone_non_increasing (cur edge : Nat) :
    pathConfidenceStep cur edge ≤ cur := by
  dsimp only [pathConfidenceStep]
  split
  · assumption
  · omega

/-- PG-04 (Q-04): Re-entering an already visited edge produces zero confidence gain. -/
theorem cycle_reentry_no_confidence_gain (visited : Bool) (cur edge : Nat) :
    cycleReentryConf visited cur edge ≤ cur := by
  cases visited
  · exact path_confidence_monotone_non_increasing cur edge
  · dsimp only [cycleReentryConf]
    omega

/-- PG-05: Raw PII is strictly rejected with PR-F02. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem pii_raw_data_strictly_forbidden :
    checkPiiPolicy true = GraphError.prF02 := by
  rfl

/-- PG-06: Graph confirmation without Mandate Registry is rejected with PR-F03. -/
theorem graph_cannot_grant_mandate (graphConfirmed : Bool) :
    authorizeExecution graphConfirmed false = GraphError.prF03 := by
  cases graphConfirmed <;> rfl

/-- PG-07: Edge template override exceeding base NAV-02-02 allowlist triggers PR-F05. -/
theorem template_override_cannot_expand_allowlist (edgeScope baseMax : Nat)
    (hgt : edgeScope > baseMax) :
    checkTemplateOverride edgeScope baseMax = GraphError.prF05 := by
  dsimp only [checkTemplateOverride]
  split
  · omega
  · rfl

/-- PG-08: TECHNICAL_VERDICT and AGENT_RECOMMENDATION have no legal effect and agents cannot sign RESOLUTION_SIGNED. -/
theorem technical_verdict_disjoint_from_resolution_signed (hasMchd : Bool) :
    artifactLegalEffect ArtifactType.technicalVerdict = false ∧
    artifactLegalEffect ArtifactType.agentRecommendation = false ∧
    artifactLegalEffect ArtifactType.resolutionSigned = true ∧
    checkSignatory SignatoryKind.agent ArtifactType.resolutionSigned hasMchd = ProtocolError.prtF01 := by
  refine ⟨rfl, rfl, rfl, ?_⟩
  cases hasMchd <;> rfl

/-- PG-09: Self-review or same-family review is strictly rejected by ATK-05 / ATK-09 (PRT-F02). -/
theorem atk05_09_self_review_forbidden (sameMandate sameKey sameFamily : Bool) :
    checkReviewer true sameMandate sameKey sameFamily = ProtocolError.prtF02 ∧
    checkReviewer sameMandate true sameKey sameFamily = ProtocolError.prtF02 := by
  constructor
  · dsimp only [checkReviewer]
    split
    · rfl
    · simp_all
  · dsimp only [checkReviewer]
    split
    · rfl
    · simp_all

/-- PG-10: Revoked mandate immediately triggers KILL_SWITCH (PRT-F03). -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem mandate_revoked_triggers_kill_switch :
    checkMandateActive false = ProtocolError.prtF03 := by
  rfl

/-- PG-11: Effective scope in agent exchange never exceeds mandate scope (PRT-12). -/
theorem prt12_no_privilege_escalation (req mandate : Nat) :
    effectiveScope req mandate ≤ mandate := by
  dsimp only [effectiveScope]
  split
  · assumption
  · omega

/-- PG-12 (#270): Agent recipient is strictly forbidden for LETTER and NORMATIVE, and for any legalEffect = true. -/
theorem agent_can_only_receive_order_without_legal_effect :
    checkInitiativeAddressing RecipientKind.agent DocumentKind.letter false = ProtocolError.prtF01 ∧
    checkInitiativeAddressing RecipientKind.agent DocumentKind.normative false = ProtocolError.prtF01 ∧
    checkInitiativeAddressing RecipientKind.agent DocumentKind.order true = ProtocolError.prtF01 ∧
    checkInitiativeAddressing RecipientKind.agent DocumentKind.order false = ProtocolError.ok := by
  exact ⟨rfl, rfl, rfl, rfl⟩

end FrontierDoc.ProcessGraphAndProtocolInvariants
