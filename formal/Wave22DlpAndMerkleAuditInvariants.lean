/-
  FrontierDoc — Open Enterprise Edition (dev/v0.1.0, Layer II)
  Module: formal/Wave22DlpAndMerkleAuditInvariants.lean
  Basis: ADR-012 Wave 2.2 (152-FZ Server-Side DLP + Merkle Audit Commitment + PreviewDiff Anti-Replay)

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (src/, ADR-001) untouched (0 bytes diff).
  - 7 formal theorems: W22-DLP-01, W22-DLP-02, W22-AUD-01, W22-AUD-02, W22-LIVE-01, W22-AUD-03, W22-AUD-04.
-/

namespace FrontierDoc.Formal.Wave22DlpAndMerkleAudit

inductive Wave22MutationKind where
  | archive_document
  | restore_document
  | execute_ai_admin
  | change_role
  | physical_delete
  | ai_esign
  deriving DecidableEq, Repr

/-- Server-side 152-FZ DLP outbound admission predicate before any LLM call (W22-DLP-01). -/
def admitLlmOutbound (piiTokenized sessionBound : Bool) (rawPiiRemaining : Nat) : Bool :=
  piiTokenized && sessionBound && decide (rawPiiRemaining = 0)

/-- Session- and actor-bound detokenization predicate (W22-DLP-02). -/
def admitDetokenize (reqSession vaultSession reqActor vaultActor : Nat) : Bool :=
  decide (reqSession = vaultSession) && decide (reqActor = vaultActor)

/-- Wave 2.2 mutation admission preserving 3 legal prohibitions (W22-AUD-02). -/
def isLegallyForbiddenMutation (kind : Wave22MutationKind) : Bool :=
  match kind with
  | .physical_delete | .ai_esign => true
  | _ => false

def admitWave22Mutation
    (kind : Wave22MutationKind)
    (authorized humanConfirmed merkleCommitted : Bool) : Bool :=
  if isLegallyForbiddenMutation kind then false
  else authorized && humanConfirmed && merkleCommitted

/-- Next Merkle log size transition on an admitted mutation (W22-AUD-01). -/
def nextAuditLogSize (currentSize : Nat) (mutationAdmitted : Bool) : Nat :=
  if mutationAdmitted then currentSize + 1 else currentSize

/-- PreviewDiff hash-binding and single-use anti-replay admission (W22-LIVE-01). -/
def admitConfirmedPreview
    (confirmedHash previewHash : Nat)
    (tokenAlreadyUsed humanConfirmed : Bool) : Bool :=
  decide (confirmedHash = previewHash) && (!tokenAlreadyUsed) && humanConfirmed

/-- Merkle audit receipt leaf-index bounds check (W22-AUD-03). -/
def validAuditReceiptBounds (leafIndex logSize : Nat) : Bool :=
  decide (logSize > 0) && decide (leafIndex < logSize)

inductive CanonicalDocStatus where
  | draft
  | in_review
  | signed
  | archived
  deriving DecidableEq, Repr

/-- Emitting an AiRiskFlagged audit event is side-effect-only on DocStatus (63-FZ: AI is not a legal subject). -/
def statusAfterAiRiskFlag (s : CanonicalDocStatus) (_riskScore : Nat) : CanonicalDocStatus :=
  s

/-! ### 7 Formal Theorems -/

/-- W22-DLP-01: Untokenized payload, unbound session, or any remaining raw PII unconditionally blocks LLM egress. -/
theorem w22_dlp01_no_raw_pii_outbound_to_llm
    (piiTokenized sessionBound : Bool) (rawPiiRemaining : Nat) :
    (admitLlmOutbound false sessionBound rawPiiRemaining = false) ∧
    (admitLlmOutbound piiTokenized false rawPiiRemaining = false) ∧
    (0 < rawPiiRemaining → admitLlmOutbound piiTokenized sessionBound rawPiiRemaining = false) := by
  refine ⟨?_, ?_, ?_⟩
  · simp [admitLlmOutbound]
  · cases piiTokenized <;> simp [admitLlmOutbound]
  · intro hPos
    have hNe : decide (rawPiiRemaining = 0) = false := by
      rw [decide_eq_false_iff_not]; omega
    cases piiTokenized <;> cases sessionBound <;> simp [admitLlmOutbound, hNe]

/-- W22-DLP-02: Detokenization fails closed across mismatched session or mismatched actor. -/
theorem w22_dlp02_detokenize_requires_matching_session_and_actor
    (reqSession vaultSession reqActor vaultActor : Nat) :
    (reqSession ≠ vaultSession → admitDetokenize reqSession vaultSession reqActor vaultActor = false) ∧
    (reqActor ≠ vaultActor → admitDetokenize reqSession vaultSession reqActor vaultActor = false) := by
  constructor
  · intro hSess
    have hd : decide (reqSession = vaultSession) = false := by
      rw [decide_eq_false_iff_not]; exact hSess
    simp [admitDetokenize, hd]
  · intro hAct
    have hd : decide (reqActor = vaultActor) = false := by
      rw [decide_eq_false_iff_not]; exact hAct
    simp [admitDetokenize, hd]

/-- W22-AUD-01: Every admitted mutation strictly increases Merkle log size and never rolls back. -/
theorem w22_aud01_mutation_strictly_increments_merkle_log
    (currentSize : Nat) (admitted : Bool) :
    currentSize ≤ nextAuditLogSize currentSize admitted ∧
    (admitted = true → currentSize < nextAuditLogSize currentSize admitted) := by
  constructor
  · cases admitted <;> simp [nextAuditLogSize] <;> omega
  · intro hAdm
    simp [nextAuditLogSize, hAdm]

/-- W22-AUD-02: Physical deletion and AI e-signature remain unconditionally forbidden in Wave 2.2. -/
theorem w22_aud02_wave22_preserves_zero_deletion_and_no_ai_esign
    (authorized humanConfirmed merkleCommitted : Bool) :
    admitWave22Mutation .physical_delete authorized humanConfirmed merkleCommitted = false ∧
    admitWave22Mutation .ai_esign authorized humanConfirmed merkleCommitted = false := by
  constructor <;> simp [admitWave22Mutation, isLegallyForbiddenMutation]

/-- W22-LIVE-01: Confirmed PreviewDiff fails closed on hash mismatch, replay, or missing human confirmation. -/
theorem w22_live01_preview_diff_hash_binding_and_anti_replay
    (confirmedHash previewHash : Nat) (tokenUsed humanConfirmed : Bool) :
    (confirmedHash ≠ previewHash → admitConfirmedPreview confirmedHash previewHash tokenUsed humanConfirmed = false) ∧
    (admitConfirmedPreview confirmedHash previewHash true humanConfirmed = false) ∧
    (admitConfirmedPreview confirmedHash previewHash tokenUsed false = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hNe
    have hd : decide (confirmedHash = previewHash) = false := by
      rw [decide_eq_false_iff_not]; exact hNe
    simp [admitConfirmedPreview, hd]
  · cases humanConfirmed <;> simp [admitConfirmedPreview]
  · cases tokenUsed <;> simp [admitConfirmedPreview]

/-- W22-AUD-03: Merkle audit receipt rejects empty log or out-of-bounds leaf index. -/
theorem w22_aud03_receipt_bounds_valid_for_nonzero_log
    (leafIndex logSize : Nat) :
    (logSize = 0 → validAuditReceiptBounds leafIndex logSize = false) ∧
    (logSize ≤ leafIndex → validAuditReceiptBounds leafIndex logSize = false) := by
  constructor
  · intro h0
    have hd : decide (logSize > 0) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [validAuditReceiptBounds, hd]
  · intro hOob
    have hd : decide (leafIndex < logSize) = false := by
      rw [decide_eq_false_iff_not]; omega
    simp [validAuditReceiptBounds, hd]


/-- W22-AUD-04: AiRiskFlagged is an audit event only and never transitions a non-signed document to Signed. -/
theorem w22_aud04_ai_risk_flagged_never_transitions_to_signed
    (s : CanonicalDocStatus) (riskScore : Nat) (hNotSigned : s ≠ .signed) :
    statusAfterAiRiskFlag s riskScore ≠ .signed := by
  cases s <;> simp [statusAfterAiRiskFlag] at hNotSigned ⊢

end FrontierDoc.Formal.Wave22DlpAndMerkleAudit
