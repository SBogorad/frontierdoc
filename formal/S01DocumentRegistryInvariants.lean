/-
  S01DocumentRegistryInvariants.lean
  Clean-Room MIT — FrontierDoc (dev/v0.1.0, Layer II satellite)
  Pure Lean 4.9.0 core (0 imports, 0 Mathlib, 0 sorry/admit/axiom/native_decide).

  Formalizes core acceptance invariants S01-T1..T6 from TZ No. 37 §17 & Aegis Directive
  2026-12-08-dev-v0.1.0-aegis-task-laplace-archimedes-s01-s16-tdd.
-/

namespace FrontierDoc.S01DocumentRegistry

inductive DocStatus where
  | draft
  | inApproval
  | signed
  | registered
  | archived
  deriving DecidableEq, Repr

inductive ActorRole where
  | author
  | coauthor
  | editor
  | humanSignerMchd003
  | registrarAgent
  | analysisAgent
  | archivist
  | outsider
  deriving DecidableEq, Repr

inductive ErrorCode where
  | signedDocumentImmutable
  | revokeReasonRequired
  | registrationRequiresHumanSignature
  | onlyEditorCanDiscardBranch
  | documentNotFound404
  | physicalDeleteForbidden
  | agentProcessingForbidden
  deriving DecidableEq, Repr

inductive ReadResult where
  | okContent
  | okMetadataOnly
  | notFound404
  | rejected (err : ErrorCode)
  deriving DecidableEq, Repr

inductive TransitionResult (α : Type) where
  | ok (value : α)
  | rejected (err : ErrorCode) (unchanged : α)
  deriving DecidableEq, Repr

structure DocumentState where
  docId : Nat
  version : Nat
  status : DocStatus
  signedByHumanMchd003 : Bool
  hasConflict : Bool
  agentProcessingAllowed : Bool
  bodyHash : Nat
  attachmentsHash : Nat
  deriving DecidableEq, Repr

def directEditBodyOrAttachments (doc : DocumentState) (newBodyHash newAttachHash : Nat) :
    TransitionResult DocumentState :=
  match doc.status with
  | .signed => .rejected .signedDocumentImmutable doc
  | .registered => .rejected .signedDocumentImmutable doc
  | .archived => .rejected .signedDocumentImmutable doc
  | .draft =>
      .ok { doc with bodyHash := newBodyHash, attachmentsHash := newAttachHash }
  | .inApproval =>
      .ok { doc with bodyHash := newBodyHash, attachmentsHash := newAttachHash }

def revokeSignedDocument (doc : DocumentState) (reasonNonEmpty : Bool) :
    TransitionResult DocumentState :=
  match doc.status, reasonNonEmpty with
  | .signed, true =>
      .ok { doc with
        version := doc.version + 1
        status := .draft
        signedByHumanMchd003 := false }
  | .signed, false =>
      .rejected .revokeReasonRequired doc
  | _, _ =>
      .rejected .signedDocumentImmutable doc

def registerDocument (doc : DocumentState) (actor : ActorRole) :
    TransitionResult DocumentState :=
  match doc.status, doc.signedByHumanMchd003, actor with
  | .signed, true, .registrarAgent =>
      .ok { doc with status := .registered }
  | .signed, true, .humanSignerMchd003 =>
      .ok { doc with status := .registered }
  | .signed, true, .editor =>
      .ok { doc with status := .registered }
  | _, _, _ =>
      .rejected .registrationRequiresHumanSignature doc

def discardBranch (doc : DocumentState) (actor : ActorRole) :
    TransitionResult DocumentState :=
  match actor with
  | .editor => .ok doc
  | _ => .rejected .onlyEditorCanDiscardBranch doc

def resolveConflict (doc : DocumentState) : DocumentState :=
  { doc with version := doc.version + 1, hasConflict := false }

def physicalDelete (doc : DocumentState) : TransitionResult DocumentState :=
  .rejected .physicalDeleteForbidden doc

def restoreFromArchive (doc : DocumentState) : TransitionResult DocumentState :=
  match doc.status with
  | .archived =>
      .ok { doc with version := doc.version + 1, status := .draft }
  | _ =>
      .rejected .signedDocumentImmutable doc

def getById (doc : DocumentState) (actor : ActorRole) (hasMandate : Bool) : ReadResult :=
  match actor, hasMandate, doc.status, doc.agentProcessingAllowed with
  | .outsider, false, _, _ => .notFound404
  | .archivist, false, .archived, _ => .okMetadataOnly
  | .analysisAgent, true, _, false => .rejected .agentProcessingForbidden
  | _, false, _, _ => .notFound404
  | _, true, _, _ => .okContent

def visibleInNormalSearch (doc : DocumentState) (hasMandate : Bool) : Bool :=
  match doc.status, hasMandate with
  | .archived, _ => false
  | _, false => false
  | _, true => true

/-! ### Formal Theorems (S01-T1 .. S01-T6) -/

/-- S01-T1a: Direct edit of text or attachments on a signed document is rejected
    and preserves the exact document state without mutation. -/
theorem s01_signed_direct_edit_rejected_and_preserves_state
    (doc : DocumentState) (newBody newAttach : Nat)
    (hSigned : doc.status = .signed) :
    directEditBodyOrAttachments doc newBody newAttach =
      .rejected .signedDocumentImmutable doc := by
  unfold directEditBodyOrAttachments
  rw [hSigned]

/-- S01-T1b: Revoking a signed document requires a non-empty reason;
    with a reason it yields a new draft version (`version + 1`),
    without a reason it is rejected without state mutation. -/
theorem s01_revoke_requires_reason_and_increments_version
    (doc : DocumentState) (hSigned : doc.status = .signed) :
    (revokeSignedDocument doc false = .rejected .revokeReasonRequired doc) ∧
    (revokeSignedDocument doc true =
      .ok { doc with
        version := doc.version + 1
        status := .draft
        signedByHumanMchd003 := false }) := by
  constructor
  · unfold revokeSignedDocument
    rw [hSigned]
  · unfold revokeSignedDocument
    rw [hSigned]

/-- S01-T2: Draft and in-approval documents cannot be registered;
    a human-signed (MCHD 003) document can be registered by a registrar agent. -/
theorem s01_registration_requires_human_mchd_signature
    (doc : DocumentState) (actor : ActorRole) :
    (doc.status = .draft →
      registerDocument doc actor = .rejected .registrationRequiresHumanSignature doc) ∧
    (doc.status = .inApproval →
      registerDocument doc actor = .rejected .registrationRequiresHumanSignature doc) ∧
    (doc.status = .signed → doc.signedByHumanMchd003 = true →
      registerDocument doc .registrarAgent = .ok { doc with status := .registered }) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hDraft
    unfold registerDocument
    rw [hDraft]
  · intro hApproval
    unfold registerDocument
    rw [hApproval]
  · intro hSigned hMchd
    unfold registerDocument
    rw [hSigned, hMchd]

/-- S01-T3: Only an editor may discard a co-author branch, and resolving a conflict
    increments the document version while clearing the conflict marker. -/
theorem s01_branch_discard_restricted_to_editor_and_resolve_clears_conflict
    (doc : DocumentState) (actor : ActorRole) (hNotEditor : actor ≠ .editor) :
    (discardBranch doc actor = .rejected .onlyEditorCanDiscardBranch doc) ∧
    ((resolveConflict doc).hasConflict = false) ∧
    ((resolveConflict doc).version = doc.version + 1) := by
  refine ⟨?_, ?_, ?_⟩
  · unfold discardBranch
    cases actor with
    | editor => exact False.elim (hNotEditor rfl)
    | author => rfl
    | coauthor => rfl
    | humanSignerMchd003 => rfl
    | registrarAgent => rfl
    | analysisAgent => rfl
    | archivist => rfl
    | outsider => rfl
  · rfl
  · rfl

/-- S01-T4 & S01-T5: Unauthorized actor gets 404 (not 403) and zero search hits;
    archived documents are hidden from normal search, archivist without mandate
    sees metadata only, and physical delete is unconditionally forbidden. -/
theorem s01_acl_invisible_404_and_archive_no_physical_delete
    (doc : DocumentState) :
    (getById doc .outsider false = .notFound404) ∧
    (visibleInNormalSearch doc false = false) ∧
    (doc.status = .archived → visibleInNormalSearch doc true = false) ∧
    (doc.status = .archived → getById doc .archivist false = .okMetadataOnly) ∧
    (physicalDelete doc = .rejected .physicalDeleteForbidden doc) := by
  refine ⟨?_, ?_, ?_, ?_, ?_⟩
  · unfold getById
    rfl
  · unfold visibleInNormalSearch
    cases doc.status <;> rfl
  · intro hArch
    unfold visibleInNormalSearch
    rw [hArch]
  · intro hArch
    unfold getById
    rw [hArch]
  · rfl

/-- S01-T6: When `agentProcessingAllowed = false`, an analysis agent is rejected
    fail-closed even when holding a valid read mandate. -/
theorem s01_agent_processing_false_blocks_agent_read
    (doc : DocumentState) (hDisabled : doc.agentProcessingAllowed = false) :
    getById doc .analysisAgent true = .rejected .agentProcessingForbidden := by
  unfold getById
  rw [hDisabled]

end FrontierDoc.S01DocumentRegistry
