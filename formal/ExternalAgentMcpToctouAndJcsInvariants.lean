/-
  FrontierDoc (UKLAD) - Wave 2.3a MCP Gateway, TOCTOU Signoff & RFC 8785 JCS Invariants
  Lean 4.9.0 standalone (zero external imports, constructive proofs).
  Aegis Directive 2026-12-11 Section 2 (on top of f43447d / 92af64f0...).
-/

namespace FrontierDoc.McpToctouAndJcs

inductive McpOperation where
  | readAcl
  | draftS01
  | previewGroupDiff
  | analyzeS16Impact
  | signDocument63Fz
  | manualStatusChange
  | physicalDelete405
  deriving DecidableEq, Repr

structure ExternalAgentCall where
  tokenRevoked : Bool
  tokenEpoch : Nat
  currentEpoch : Nat
  strictTokenized152Fz : Bool
  hasDelegator : Bool
  op : McpOperation
  deriving DecidableEq, Repr

def opAllowedForExternalAgent : McpOperation -> Bool
  | McpOperation.readAcl => true
  | McpOperation.draftS01 => true
  | McpOperation.previewGroupDiff => true
  | McpOperation.analyzeS16Impact => true
  | McpOperation.signDocument63Fz => false
  | McpOperation.manualStatusChange => false
  | McpOperation.physicalDelete405 => false

def allowExternalAgentCall (c : ExternalAgentCall) : Bool :=
  !c.tokenRevoked
    && decide (c.tokenEpoch = c.currentEpoch)
    && decide (0 < c.currentEpoch)
    && c.strictTokenized152Fz
    && c.hasDelegator
    && opAllowedForExternalAgent c.op

structure HumanSignoffToctouCheck where
  oneTimeUse : Bool
  ttlSeconds : Nat
  validUrlPrefix : Bool
  expectedDiffSha : Nat
  actualDiffSha : Nat
  expectedRevSha : Nat
  actualRevSha : Nat
  deriving DecidableEq, Repr

def verifySignoffToctou (h : HumanSignoffToctouCheck) : Bool :=
  h.oneTimeUse
    && decide (60 <= h.ttlSeconds)
    && decide (h.ttlSeconds <= 3600)
    && h.validUrlPrefix
    && decide (h.expectedDiffSha = h.actualDiffSha)
    && decide (h.expectedRevSha = h.actualRevSha)

/-- Canonical ordering of two distinct JCS keys (models RFC 8785 pairwise key swap invariance). -/
def canonicalPair (a b : Nat) : Nat × Nat :=
  if a <= b then (a, b) else (b, a)

structure CrdtMerkleCommitCheck where
  jcsCanonicalValid : Bool
  noDuplicateKeys : Bool
  validBaseRevision : Bool
  strictTokenized152Fz : Bool
  deriving DecidableEq, Repr

def allowCrdtMerkleCommit (c : CrdtMerkleCommitCheck) : Bool :=
  c.jcsCanonicalValid
    && c.noDuplicateKeys
    && c.validBaseRevision
    && c.strictTokenized152Fz

/-- MCP-01: Any revoked token or stale membership_epoch is immediately denied. -/
theorem mcp01_epoch_mismatch_or_revoked_invalidates_token
    (c : ExternalAgentCall)
    (h : c.tokenRevoked = true ∨ c.tokenEpoch ≠ c.currentEpoch) :
    allowExternalAgentCall c = false := by
  cases h with
  | inl hRev =>
      simp [allowExternalAgentCall, hRev]
  | inr hEpoch =>
      simp [allowExternalAgentCall, hEpoch]

/-- MCP-02: An external AI agent can never sign (63-FZ), manually change status, or DELETE (405). -/
theorem mcp02_external_agent_never_signs_or_deletes
    (c : ExternalAgentCall)
    (hOp : c.op = McpOperation.signDocument63Fz
         ∨ c.op = McpOperation.manualStatusChange
         ∨ c.op = McpOperation.physicalDelete405) :
    allowExternalAgentCall c = false := by
  rcases hOp with hSign | hStat | hDel
  · simp [allowExternalAgentCall, opAllowedForExternalAgent, hSign]
  · simp [allowExternalAgentCall, opAllowedForExternalAgent, hStat]
  · simp [allowExternalAgentCall, opAllowedForExternalAgent, hDel]

/-- MCP-03: Any allowed external agent call guarantees strict_tokenized 152-FZ DLP,
    explicit delegator attribution, active epoch match, and non-revoked token. -/
theorem mcp03_external_agent_requires_strict_tokenized_dlp_and_delegation
    (c : ExternalAgentCall)
    (hOk : allowExternalAgentCall c = true) :
    c.tokenRevoked = false ∧ c.tokenEpoch = c.currentEpoch ∧
    0 < c.currentEpoch ∧ c.strictTokenized152Fz = true ∧ c.hasDelegator = true := by
  simp only [allowExternalAgentCall, Bool.and_eq_true, Bool.not_eq_true', decide_eq_true_eq] at hOk
  rcases hOk with ⟨⟨⟨⟨⟨hRev, hEq⟩, hPos⟩, hDlp⟩, hDel⟩, _⟩
  exact ⟨hRev, hEq, hPos, hDlp, hDel⟩

/-- MCP-04: Valid human_signoff_url handoff is one-time, TTL in [60, 3600], and TOCTOU-bound. -/
theorem mcp04_human_signoff_handoff_requires_one_time_and_bounded_ttl
    (h : HumanSignoffToctouCheck)
    (hOk : verifySignoffToctou h = true) :
    h.oneTimeUse = true ∧ 60 ≤ h.ttlSeconds ∧ h.ttlSeconds ≤ 3600 ∧
    h.validUrlPrefix = true ∧ h.expectedDiffSha = h.actualDiffSha ∧ h.expectedRevSha = h.actualRevSha := by
  simp only [verifySignoffToctou, Bool.and_eq_true, decide_eq_true_eq] at hOk
  rcases hOk with ⟨⟨⟨⟨⟨hOne, hMin⟩, hMax⟩, hPref⟩, hDiff⟩, hRev⟩
  exact ⟨hOne, hMin, hMax, hPref, hDiff, hRev⟩

/-- MCP-05 (TOCTOU): Any mismatch in diff_sha256 or revision_sha256 unconditionally blocks signing. -/
theorem mcp05_toctou_diff_or_revision_mismatch_rejects_signoff
    (h : HumanSignoffToctouCheck)
    (hTamper : h.expectedDiffSha ≠ h.actualDiffSha ∨ h.expectedRevSha ≠ h.actualRevSha) :
    verifySignoffToctou h = false := by
  cases hTamper with
  | inl hDiff =>
      simp [verifySignoffToctou, hDiff]
  | inr hRev =>
      simp [verifySignoffToctou, hRev]

/-- MCP-06 (RFC 8785 JCS): Canonical key ordering is invariant under key swap (order-independent). -/
theorem mcp06_jcs_canonical_pair_swap_invariant (a b : Nat) :
    canonicalPair a b = canonicalPair b a := by
  unfold canonicalPair
  by_cases h1 : a <= b
  · by_cases h2 : b <= a
    · have hEq : a = b := by omega
      simp [h1, h2, hEq]
    · simp [h1, h2]
  · have h2 : b <= a := by omega
    simp [h1, h2]

/-- MCP-07 (CRDT -> Merkle): Commit gate requires canonical JCS, no duplicate keys, valid base revision, and 152-FZ DLP. -/
theorem mcp07_crdt_merkle_commit_requires_canonical_jcs_and_dlp
    (c : CrdtMerkleCommitCheck)
    (hOk : allowCrdtMerkleCommit c = true) :
    c.jcsCanonicalValid = true ∧ c.noDuplicateKeys = true ∧
    c.validBaseRevision = true ∧ c.strictTokenized152Fz = true := by
  simp only [allowCrdtMerkleCommit, Bool.and_eq_true] at hOk
  rcases hOk with ⟨⟨⟨hJcs, hDup⟩, hRev⟩, hDlp⟩
  exact ⟨hJcs, hDup, hRev, hDlp⟩

end FrontierDoc.McpToctouAndJcs
