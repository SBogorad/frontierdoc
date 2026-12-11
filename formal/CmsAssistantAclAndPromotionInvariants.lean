/-
  FrontierDoc — Open Enterprise Edition (dev/v0.1.0, Layer II)
  Module: formal/CmsAssistantAclAndPromotionInvariants.lean
  Basis: Directive 2026-12-11 (CMS Group Command API, Personal AI Assistant ACL Isolation, Promotion Gate)

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (src/, ADR-001) untouched (0 bytes diff).
  - 8 formal theorems: CMS-01..03, ACL-01..03, PG-01..02.
-/

namespace FrontierDoc.Formal.CmsAssistantAclAndPromotion

inductive ActorChannel where
  | web_ui_human
  | ai_admin_agent
  | personal_ai_assistant
  deriving DecidableEq, Repr

inductive GroupCommand where
  | create_group
  | add_member
  | remove_member
  | set_role
  | archive_group
  | delete_group
  | ai_sign_document
  deriving DecidableEq, Repr

inductive DocVisibility where
  | group_shared
  | user_private
  deriving DecidableEq, Repr

inductive ValidatorVerdict where
  | pass
  | warn
  | block
  deriving DecidableEq, Repr

def isCriticalCommand (cmd : GroupCommand) : Bool :=
  match cmd with
  | .remove_member | .set_role | .archive_group => true
  | _ => false

def isForbiddenCommand (cmd : GroupCommand) : Bool :=
  match cmd with
  | .delete_group | .ai_sign_document => true
  | _ => false

/-- Unified Group Command API admission predicate (CMS-01..03). -/
def admitGroupCommand
    (cmd : GroupCommand)
    (initiatorRoleRank targetRoleRank : Nat)
    (hasPreviewDiff humanConfirmed : Bool) : Bool :=
  if isForbiddenCommand cmd then false
  else
    let withinDelegation := decide (targetRoleRank ≤ initiatorRoleRank)
    let confirmOk := if isCriticalCommand cmd then hasPreviewDiff && humanConfirmed else true
    withinDelegation && confirmOk

/-- Pre-retrieval ACL filter for Personal AI Assistants (ACL-01..03). -/
def assistantCanReadDoc
    (assistantOwnerUserId docOwnerUserId : Nat)
    (userActiveInDocGroup : Bool)
    (docVis : DocVisibility)
    (explicitReader : Bool)
    (epochMatches : Bool)
    (piiTokenized : Bool)
    (_promptInjectionPresent : Bool) : Bool :=
  userActiveInDocGroup &&
  epochMatches &&
  piiTokenized &&
  (docVis == .group_shared || assistantOwnerUserId == docOwnerUserId || explicitReader)

/-- Promotion Gate admission predicate (PG-01..02). -/
def admitPromotion
    (vLegal63 vPrivacy152 vInfosec : ValidatorVerdict)
    (s16SnapshotReady t4OwnerReady : Bool)
    (humanSignoffMchd003 : Bool) : Bool :=
  (vLegal63 != .block) &&
  (vPrivacy152 != .block) &&
  (vInfosec != .block) &&
  s16SnapshotReady &&
  t4OwnerReady &&
  humanSignoffMchd003

/-! ### 8 Formal Theorems (CMS-01..03, ACL-01..03, PG-01..02) -/

/-- CMS-01: AI Admin Agent cannot execute a command that escalates targetRoleRank above initiatorRoleRank. -/
theorem cms01_ai_admin_cannot_escalate_above_initiator
    (cmd : GroupCommand) (initRank targetRank : Nat) (prev conf : Bool)
    (hEsc : initRank < targetRank) :
    admitGroupCommand cmd initRank targetRank prev conf = false := by
  have hLe : decide (targetRank ≤ initRank) = false := by
    rw [decide_eq_false_iff_not]; omega
  cases cmd <;> simp [admitGroupCommand, isForbiddenCommand, isCriticalCommand, hLe]

/-- CMS-02: Critical commands (remove_member, set_role, archive_group) require both preview diff and human confirmation. -/
theorem cms02_critical_command_requires_preview_and_human_confirmation
    (cmd : GroupCommand) (initRank targetRank : Nat) (prev conf : Bool)
    (hCrit : isCriticalCommand cmd = true)
    (hAdmit : admitGroupCommand cmd initRank targetRank prev conf = true) :
    prev = true ∧ conf = true := by
  cases cmd <;> simp [isCriticalCommand] at hCrit
  all_goals
    cases prev <;> cases conf <;>
      simp [admitGroupCommand, isForbiddenCommand, isCriticalCommand] at hAdmit ⊢

/-- CMS-03: Physical delete (delete_group) and AI e-signature (ai_sign_document) are unconditionally rejected. -/
theorem cms03_physical_delete_and_ai_signature_always_forbidden
    (initRank targetRank : Nat) (prev conf : Bool) :
    admitGroupCommand .delete_group initRank targetRank prev conf = false ∧
    admitGroupCommand .ai_sign_document initRank targetRank prev conf = false := by
  constructor <;> simp [admitGroupCommand, isForbiddenCommand]

/-- ACL-01: Personal AI assistant never reads documents outside its owner's active group,
    nor private documents of another user without explicit reader grant. -/
theorem acl01_personal_assistant_strict_isolation_no_cross_group_or_private_leak
    (u docOwner : Nat) (vis : DocVisibility) (expReader epOk piiOk inj : Bool) :
    (assistantCanReadDoc u docOwner false vis expReader epOk piiOk inj = false) ∧
    (u ≠ docOwner →
      assistantCanReadDoc u docOwner true .user_private false epOk piiOk inj = false) := by
  constructor
  · simp [assistantCanReadDoc]
  · intro hNe
    have hBeq : (u == docOwner) = false := beq_false_of_ne hNe
    simp [assistantCanReadDoc, hBeq]

/-- ACL-02: Prompt injection flag has zero effect on the pre-retrieval ACL decision. -/
theorem acl02_prompt_injection_cannot_widen_pre_retrieval_acl
    (u docOwner : Nat) (inGroup : Bool) (vis : DocVisibility) (expReader epOk piiOk : Bool) :
    assistantCanReadDoc u docOwner inGroup vis expReader epOk piiOk true =
    assistantCanReadDoc u docOwner inGroup vis expReader epOk piiOk false := by
  cases inGroup <;> cases epOk <;> cases piiOk <;> simp [assistantCanReadDoc]

/-- ACL-03: Revoked/stale membership epoch or untokenized PII (152-FZ) always fails closed. -/
theorem acl03_revoked_member_or_untokenized_pii_fail_closed
    (u docOwner : Nat) (inGroup : Bool) (vis : DocVisibility) (expReader epOk piiOk inj : Bool) :
    assistantCanReadDoc u docOwner inGroup vis expReader false piiOk inj = false ∧
    assistantCanReadDoc u docOwner inGroup vis expReader epOk false inj = false := by
  constructor <;> cases inGroup <;> simp [assistantCanReadDoc]

/-- PG-01: Any hard veto (BLOCK) from 63-FZ, 152-FZ, or InfoSec blocks promotion unconditionally. -/
theorem pg01_promotion_hard_veto_cannot_be_overridden
    (vLegal vPriv vSec : ValidatorVerdict) (s16 t4 human : Bool) :
    admitPromotion .block vPriv vSec s16 t4 human = false ∧
    admitPromotion vLegal .block vSec s16 t4 human = false ∧
    admitPromotion vLegal vPriv .block s16 t4 human = false := by
  refine ⟨?_, ?_, ?_⟩
  · simp [admitPromotion]
  · cases vLegal <;> simp [admitPromotion]
  · cases vLegal <;> cases vPriv <;> simp [admitPromotion]

/-- PG-02: Promotion cannot succeed without explicit human sign-off (never autonomous AI promotion). -/
theorem pg02_promotion_requires_human_signoff_never_ai_alone
    (vLegal vPriv vSec : ValidatorVerdict) (s16 t4 : Bool) :
    admitPromotion vLegal vPriv vSec s16 t4 false = false := by
  cases vLegal <;> cases vPriv <;> cases vSec <;> cases s16 <;> cases t4 <;> simp [admitPromotion]

end FrontierDoc.Formal.CmsAssistantAclAndPromotion
