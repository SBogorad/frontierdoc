/-
  FrontierDoc — Open Enterprise Edition (v64.2.0, Layer II)
  Module: formal/OlapBalanceInvariants.lean
  Author: Agent "Laplace" (Chief Mathematical Modeler)
  Basis: Docs #329, #334, #337, #342, #343, #344, #345, #355, #356, #357, #358

  Constraints:
  - Pure Lean 4.9.0 core (0 imports, 0 sorry, 0 axiom, 0 native_decide).
  - Layer I (ADR-001: 32 modules, 109 codes, 33 core theorems, 93/93 mutations) untouched.
  - OB-10 tactic confirmed & synchronized with Zed #356 / Aegis #357.
  - Extended with OB-13..OB-15 (3-class data_freshness_ttl, experiment_passport_v1, p95 guard).
  - Project theorem count: 125 + 3 = 128 theorems across 11 formal targets.
-/

namespace FrontierDoc.Formal.OlapBalance

/-- Three mutually exclusive normalization statuses (NO_NORM != ZERO_NORM). -/
inductive NormStatus where
  | NORMED
  | NO_NORM
  | ZERO_NORM
  deriving DecidableEq, Repr

/-- Allowed routing document kinds for OLAP adapter output. -/
inductive OlapDocKind where
  | ORDER
  | LETTER
  | NORMATIVE
  deriving DecidableEq, Repr

/-- Allowed origin sources for OLAP adapter. -/
inductive OriginSource where
  | olap_adapter
  | external_unknown
  deriving DecidableEq, Repr

/-- ProcessGraph vertex status for incoming OCEL observations. -/
inductive VertexStatus where
  | candidate
  | confirmed
  deriving DecidableEq, Repr

/-- Three domain classes for data_freshness_ttl (Council #358 §1.3). -/
inductive FreshnessClass where
  | operational_olap_slice
  | normative_catalog
  | historical_archive_pre_1917
  deriving DecidableEq, Repr

/-- Canonical 12 Fail-Closed rejection codes (OLAP-F01..06, INJ-F01..06). -/
inductive OlapFailureCode where
  | OLAP_F01 -- Schema / direction / norm_catalog_version / unit / scale_factor
  | OLAP_F02 -- Integer balance identity or NO_NORM -> 0 substitution
  | OLAP_F03 -- Temporal non-monotonicity (ts_start > ts_end) or stale operational slice
  | OLAP_F04 -- Non-canonical URN source_ref or UUIDv5 mismatch
  | OLAP_F05 -- slice_sha256 mismatch
  | OLAP_F06 -- Payload > 16384 B or external network URI in offline mode
  | INJ_F01  -- Raw PII detected instead of pii_hmac_* token
  | INJ_F02  -- Legal barrier: non-ORDER, legal_effect=true, or wrong origin_source
  | INJ_F03  -- draft_ttl_sec outside [60, 86400]
  | INJ_F04  -- Empty or invalid drill_through_process_ids
  | INJ_F05  -- Duplicate idempotency_key inside cooldown window
  | INJ_F06  -- ProcessGraph homomorphism violated (frontier3_eligible=true or non-candidate)
  deriving DecidableEq, Repr

/-- WAL audit event emitted on slice evaluation. -/
inductive WalEventType where
  | SLICE_ACCEPTED
  | SLICE_REJECTED
  deriving DecidableEq, Repr

/-- Verdict returned by the Fail-Closed Layer II OLAP ingest gate. -/
inductive SliceVerdict where
  | accept (event : WalEventType)
  | reject (code : OlapFailureCode) (event : WalEventType) (routing_blocked : Bool)
  deriving DecidableEq, Repr

/-- Integer measures block of olap_slice_v1 (no floating-point arithmetic). -/
structure OlapMeasures where
  normed_fact_total      : Nat
  unnormed_fact_total    : Nat
  full_fact_total        : Nat
  gross_positive_excess  : Int
  gross_negative_savings : Int
  cycle_net_balance      : Int
  scaled_net_balance     : Int
  deriving DecidableEq, Repr

/-- Full abstract state of an incoming olap_slice_v1 payload. -/
structure OlapSliceState where
  schema_valid             : Bool
  direction_ingest         : Bool
  catalog_semver_valid     : Bool
  unit_valid               : Bool
  scale_factor             : Nat
  measures                 : OlapMeasures
  no_norm_substituted_zero : Bool
  ts_start_epoch           : Nat
  ts_end_epoch             : Nat
  source_ref_urn_valid     : Bool
  slice_uuid_v5_valid      : Bool
  slice_sha256_valid       : Bool
  payload_bytes            : Nat
  local_artifact_urn_valid : Bool
  has_external_uri         : Bool
  has_raw_pii              : Bool
  origin_source            : OriginSource
  document_kind            : OlapDocKind
  legal_effect             : Bool
  draft_ttl_sec            : Nat
  process_ids_nonempty     : Bool
  process_ids_valid        : Bool
  idempotency_key_valid    : Bool
  idempotency_seen         : Bool
  frontier3_eligible       : Bool
  obs_count                : Nat
  all_obs_candidate        : Bool
  deriving DecidableEq, Repr

/-- Abstract state for 3-class data_freshness_ttl check (Council #358 §1.3). -/
structure FreshnessCheck where
  fclass           : FreshnessClass
  slice_age_sec    : Nat
  max_age_sec      : Nat
  now_epoch        : Nat
  valid_from_epoch : Nat
  valid_to_epoch   : Nat
  sha256_valid     : Bool
  urn_valid        : Bool
  deriving DecidableEq, Repr

/-- Abstract state for experiment_passport_v1 & Monte Carlo recalibration guard. -/
structure ExperimentPassportState where
  n_trials              : Nat
  seed_nonzero          : Bool
  input_sha256_valid    : Bool
  profile_sha256_valid  : Bool
  prev_no_norm_share_bp : Nat
  new_no_norm_share_bp  : Nat
  prev_p95_days         : Nat
  new_p95_days          : Nat
  deriving DecidableEq, Repr

def maxPayloadBytes : Nat := 16384
def minDraftTtlSec  : Nat := 60
def maxDraftTtlSec  : Nat := 86400
def maxObsQuota     : Nat := 50
def maxScaleFactor  : Nat := 100
def minMcTrials     : Nat := 1000
def maxMcTrials     : Nat := 10000

def olapF01Valid (s : OlapSliceState) : Bool :=
  s.schema_valid && s.direction_ingest && s.catalog_semver_valid &&
  s.unit_valid && (1 <= s.scale_factor) && (s.scale_factor <= maxScaleFactor)

def balanceIdentitiesHold (m : OlapMeasures) (sf : Nat) : Bool :=
  (m.normed_fact_total + m.unnormed_fact_total == m.full_fact_total) &&
  (0 <= m.gross_positive_excess) &&
  (m.gross_negative_savings <= 0) &&
  (m.gross_positive_excess + m.gross_negative_savings == m.cycle_net_balance) &&
  (m.cycle_net_balance * (sf : Int) == m.scaled_net_balance)

def olapF02Valid (s : OlapSliceState) : Bool :=
  balanceIdentitiesHold s.measures s.scale_factor && !s.no_norm_substituted_zero

def olapF03Valid (s : OlapSliceState) : Bool :=
  s.ts_start_epoch <= s.ts_end_epoch

def olapF04Valid (s : OlapSliceState) : Bool :=
  s.source_ref_urn_valid && s.slice_uuid_v5_valid

def olapF05Valid (s : OlapSliceState) : Bool :=
  s.slice_sha256_valid

def olapF06Valid (s : OlapSliceState) : Bool :=
  (s.payload_bytes <= maxPayloadBytes) && s.local_artifact_urn_valid && !s.has_external_uri

def injF01Valid (s : OlapSliceState) : Bool :=
  !s.has_raw_pii

def injF02Valid (s : OlapSliceState) : Bool :=
  (s.origin_source == .olap_adapter) &&
  (s.document_kind == .ORDER) &&
  (!s.legal_effect)

def injF03Valid (s : OlapSliceState) : Bool :=
  (minDraftTtlSec <= s.draft_ttl_sec) && (s.draft_ttl_sec <= maxDraftTtlSec)

def injF04Valid (s : OlapSliceState) : Bool :=
  s.process_ids_nonempty && s.process_ids_valid

def injF05Valid (s : OlapSliceState) : Bool :=
  s.idempotency_key_valid && !s.idempotency_seen

def injF06Valid (s : OlapSliceState) : Bool :=
  (!s.frontier3_eligible) && (1 <= s.obs_count) && (s.obs_count <= maxObsQuota) && s.all_obs_candidate

/-- Deterministic Fail-Closed evaluator matching verify_olap_slice_v1.py. -/
def validateSlice (s : OlapSliceState) : SliceVerdict :=
  if !olapF01Valid s then .reject .OLAP_F01 .SLICE_REJECTED true
  else if !olapF02Valid s then .reject .OLAP_F02 .SLICE_REJECTED true
  else if !olapF03Valid s then .reject .OLAP_F03 .SLICE_REJECTED true
  else if !olapF04Valid s then .reject .OLAP_F04 .SLICE_REJECTED true
  else if !olapF05Valid s then .reject .OLAP_F05 .SLICE_REJECTED true
  else if !olapF06Valid s then .reject .OLAP_F06 .SLICE_REJECTED true
  else if !injF01Valid s then .reject .INJ_F01 .SLICE_REJECTED true
  else if !injF02Valid s then .reject .INJ_F02 .SLICE_REJECTED true
  else if !injF03Valid s then .reject .INJ_F03 .SLICE_REJECTED true
  else if !injF04Valid s then .reject .INJ_F04 .SLICE_REJECTED true
  else if !injF05Valid s then .reject .INJ_F05 .SLICE_REJECTED true
  else if !injF06Valid s then .reject .INJ_F06 .SLICE_REJECTED true
  else .accept .SLICE_ACCEPTED

/-- 3-class data_freshness_ttl gate (Council #358 §1.3). -/
def freshnessAllowed (fc : FreshnessCheck) : Bool :=
  match fc.fclass with
  | .operational_olap_slice => fc.slice_age_sec <= fc.max_age_sec
  | .normative_catalog =>
      (fc.valid_from_epoch <= fc.now_epoch) && (fc.now_epoch <= fc.valid_to_epoch)
  | .historical_archive_pre_1917 => fc.sha256_valid && fc.urn_valid

/-- Reproducibility passport and Monte Carlo p95 non-underestimation gate. -/
def passportValid (p : ExperimentPassportState) : Bool :=
  (minMcTrials <= p.n_trials) && (p.n_trials <= maxMcTrials) &&
  p.seed_nonzero && p.input_sha256_valid && p.profile_sha256_valid &&
  (!(p.prev_no_norm_share_bp < p.new_no_norm_share_bp) || (p.prev_p95_days <= p.new_p95_days))

/-! ### 15 Formal Theorems (OB-01..OB-15) -/

/-- OB-01: Law of conservation of event mass (normed + unnormed = full_fact_total). -/
theorem ob01_conservation_of_event_mass (m : OlapMeasures) (sf : Nat)
    (h : balanceIdentitiesHold m sf = true) :
    m.normed_fact_total + m.unnormed_fact_total = m.full_fact_total := by
  simp [balanceIdentitiesHold] at h
  exact h.1.1.1.1

/-- OB-02: Net cycle balance equals excess + savings and its magnitude is bounded by gross sum. -/
theorem ob02_cycle_net_balance_bound (m : OlapMeasures) (sf : Nat)
    (h : balanceIdentitiesHold m sf = true) :
    m.gross_positive_excess + m.gross_negative_savings = m.cycle_net_balance ∧
    Int.natAbs m.cycle_net_balance <=
      Int.natAbs m.gross_positive_excess + Int.natAbs m.gross_negative_savings := by
  simp [balanceIdentitiesHold] at h
  have hsum : m.gross_positive_excess + m.gross_negative_savings = m.cycle_net_balance := h.1.2
  refine ⟨hsum, ?_⟩
  rw [← hsum]
  exact Int.natAbs_add_le m.gross_positive_excess m.gross_negative_savings

/-- OB-03: Scale factor >= 1 preserves exact integer product and zero-balance invariance. -/
theorem ob03_scaled_balance_exact_product (m : OlapMeasures) (sf : Nat)
    (h : balanceIdentitiesHold m sf = true) :
    m.cycle_net_balance * (sf : Int) = m.scaled_net_balance ∧
    (m.cycle_net_balance = 0 → m.scaled_net_balance = 0) := by
  simp [balanceIdentitiesHold] at h
  have hprod : m.cycle_net_balance * (sf : Int) = m.scaled_net_balance := h.2
  refine ⟨hprod, ?_⟩
  intro hz
  rw [← hprod, hz]
  simp

/-- OB-04: NO_NORM is strictly distinct from ZERO_NORM and substitution triggers OLAP-F02. -/
theorem ob04_no_norm_distinct_from_zero_norm (s : OlapSliceState)
    (h1 : olapF01Valid s = true)
    (hsub : s.no_norm_substituted_zero = true) :
    NormStatus.NO_NORM ≠ NormStatus.ZERO_NORM ∧
    validateSlice s = .reject .OLAP_F02 .SLICE_REJECTED true := by
  refine ⟨by decide, ?_⟩
  simp [validateSlice, h1, olapF02Valid, hsub]

/-- OB-05: Schema, direction, catalog version, or scale_factor failure triggers OLAP-F01. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem ob05_olap_f01_schema_and_catalog_gate (s : OlapSliceState)
    (h : olapF01Valid s = false) :
    validateSlice s = .reject .OLAP_F01 .SLICE_REJECTED true := by
  simp [validateSlice, h]

/-- OB-06: Any violation of integer balance identities triggers OLAP-F02. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem ob06_olap_f02_balance_violation (s : OlapSliceState)
    (h1 : olapF01Valid s = true)
    (hbal : balanceIdentitiesHold s.measures s.scale_factor = false) :
    validateSlice s = .reject .OLAP_F02 .SLICE_REJECTED true := by
  simp [validateSlice, h1, olapF02Valid, hbal]

/-- OB-07: Non-monotonic period (ts_start > ts_end) triggers OLAP-F03. -/
theorem ob07_olap_f03_temporal_monotonicity (s : OlapSliceState)
    (h1 : olapF01Valid s = true) (h2 : olapF02Valid s = true)
    (ht : s.ts_start_epoch > s.ts_end_epoch) :
    validateSlice s = .reject .OLAP_F03 .SLICE_REJECTED true := by
  have hf : olapF03Valid s = false := by
    simp [olapF03Valid]
    exact ht
  simp [validateSlice, h1, h2, hf]

/-- OB-08: URN/UUIDv5, SHA-256, and offline/16KB bounds trigger OLAP-F04/F05/F06 with routing_blocked=true. -/
theorem ob08_olap_f04_f05_f06_integrity_and_offline_gates (s : OlapSliceState)
    (h1 : olapF01Valid s = true) (h2 : olapF02Valid s = true) (h3 : olapF03Valid s = true) :
    (olapF04Valid s = false → validateSlice s = .reject .OLAP_F04 .SLICE_REJECTED true) ∧
    (olapF04Valid s = true → olapF05Valid s = false → validateSlice s = .reject .OLAP_F05 .SLICE_REJECTED true) ∧
    (olapF04Valid s = true → olapF05Valid s = true → olapF06Valid s = false →
      validateSlice s = .reject .OLAP_F06 .SLICE_REJECTED true) := by
  refine ⟨?_, ?_, ?_⟩
  · intro h4; simp [validateSlice, h1, h2, h3, h4]
  · intro h4 h5; simp [validateSlice, h1, h2, h3, h4, h5]
  · intro h4 h5 h6; simp [validateSlice, h1, h2, h3, h4, h5, h6]

/-- OB-09: Raw PII is strictly forbidden in olap_slice_v1 (INJ-F01). -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem ob09_inj_f01_zero_raw_pii (s : OlapSliceState)
    (h1 : olapF01Valid s = true) (h2 : olapF02Valid s = true) (h3 : olapF03Valid s = true)
    (h4 : olapF04Valid s = true) (h5 : olapF05Valid s = true) (h6 : olapF06Valid s = true)
    (hpii : s.has_raw_pii = true) :
    validateSlice s = .reject .INJ_F01 .SLICE_REJECTED true := by
  simp [validateSlice, h1, h2, h3, h4, h5, h6, injF01Valid, hpii]

/-- OB-10: Legal barrier (PG-12 alignment) — only ORDER with legal_effect=false and TTL in [60,86400] passes.
    Tactic confirmed & aligned with Zed #356 / Aegis #357. -/
theorem ob10_inj_f02_f03_legal_barrier_and_ttl (s : OlapSliceState)
    (h1 : olapF01Valid s = true) (h2 : olapF02Valid s = true) (h3 : olapF03Valid s = true)
    (h4 : olapF04Valid s = true) (h5 : olapF05Valid s = true) (h6 : olapF06Valid s = true)
    (hi1 : injF01Valid s = true) :
    ((s.document_kind ≠ .ORDER ∨ s.legal_effect = true ∨ s.origin_source ≠ .olap_adapter) →
      validateSlice s = .reject .INJ_F02 .SLICE_REJECTED true) ∧
    (injF02Valid s = true → (s.draft_ttl_sec < minDraftTtlSec ∨ maxDraftTtlSec < s.draft_ttl_sec) →
      validateSlice s = .reject .INJ_F03 .SLICE_REJECTED true) := by
  refine ⟨?_, ?_⟩
  · intro hbad
    have hi2 : injF02Valid s = false := by
      rcases hbad with hk | hl | ho
      · simp [injF02Valid, hk]
      · simp [injF02Valid, hl]
      · simp [injF02Valid, ho]
    simp [validateSlice, h1, h2, h3, h4, h5, h6, hi1, hi2]
  · intro hi2 httl
    have hi3 : injF03Valid s = false := by
      simp [injF03Valid] at *
      omega
    simp [validateSlice, h1, h2, h3, h4, h5, h6, hi1, hi2, hi3]

/-- OB-11: Routing process_ids, idempotency cooldown, and ProcessGraph candidate homomorphism (INJ-F04..F06). -/
theorem ob11_inj_f04_f05_f06_routing_and_homomorphism (s : OlapSliceState)
    (h1 : olapF01Valid s = true) (h2 : olapF02Valid s = true) (h3 : olapF03Valid s = true)
    (h4 : olapF04Valid s = true) (h5 : olapF05Valid s = true) (h6 : olapF06Valid s = true)
    (hi1 : injF01Valid s = true) (hi2 : injF02Valid s = true) (hi3 : injF03Valid s = true) :
    (injF04Valid s = false → validateSlice s = .reject .INJ_F04 .SLICE_REJECTED true) ∧
    (injF04Valid s = true → injF05Valid s = false → validateSlice s = .reject .INJ_F05 .SLICE_REJECTED true) ∧
    (injF04Valid s = true → injF05Valid s = true → injF06Valid s = false →
      validateSlice s = .reject .INJ_F06 .SLICE_REJECTED true) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hi4; simp [validateSlice, h1, h2, h3, h4, h5, h6, hi1, hi2, hi3, hi4]
  · intro hi4 hi5; simp [validateSlice, h1, h2, h3, h4, h5, h6, hi1, hi2, hi3, hi4, hi5]
  · intro hi4 hi5 hi6; simp [validateSlice, h1, h2, h3, h4, h5, h6, hi1, hi2, hi3, hi4, hi5, hi6]

/-- OB-12: Acceptance guarantees all 12 invariants simultaneously and emits SLICE_ACCEPTED. -/
theorem ob12_accepted_slice_satisfies_all_invariants (s : OlapSliceState) (ev : WalEventType)
    (hacc : validateSlice s = .accept ev) :
    ev = .SLICE_ACCEPTED ∧
    s.measures.normed_fact_total + s.measures.unnormed_fact_total = s.measures.full_fact_total ∧
    s.measures.gross_positive_excess + s.measures.gross_negative_savings = s.measures.cycle_net_balance ∧
    s.measures.cycle_net_balance * (s.scale_factor : Int) = s.measures.scaled_net_balance ∧
    s.no_norm_substituted_zero = false ∧
    s.ts_start_epoch <= s.ts_end_epoch ∧
    s.payload_bytes <= maxPayloadBytes ∧
    s.has_external_uri = false ∧
    s.has_raw_pii = false ∧
    s.document_kind = .ORDER ∧
    s.legal_effect = false ∧
    s.frontier3_eligible = false ∧
    s.all_obs_candidate = true := by
  unfold validateSlice at hacc
  by_cases h1 : olapF01Valid s = true <;> simp [h1] at hacc
  by_cases h2 : olapF02Valid s = true <;> simp [h2] at hacc
  by_cases h3 : olapF03Valid s = true <;> simp [h3] at hacc
  by_cases h4 : olapF04Valid s = true <;> simp [h4] at hacc
  by_cases h5 : olapF05Valid s = true <;> simp [h5] at hacc
  by_cases h6 : olapF06Valid s = true <;> simp [h6] at hacc
  by_cases hi1 : injF01Valid s = true <;> simp [hi1] at hacc
  by_cases hi2 : injF02Valid s = true <;> simp [hi2] at hacc
  by_cases hi3 : injF03Valid s = true <;> simp [hi3] at hacc
  by_cases hi4 : injF04Valid s = true <;> simp [hi4] at hacc
  by_cases hi5 : injF05Valid s = true <;> simp [hi5] at hacc
  by_cases hi6 : injF06Valid s = true <;> simp [hi6] at hacc
  simp [olapF02Valid, balanceIdentitiesHold, olapF03Valid, olapF06Valid,
        injF01Valid, injF02Valid, injF06Valid] at h2 h3 h6 hi1 hi2 hi6
  refine ⟨?_, h2.1.1.1.1.1, h2.1.1.2, h2.1.2, h2.2, h3, h6.1.1, h6.2, hi1, hi2.1.2, hi2.2, hi6.1.1.1, hi6.2⟩
  exact hacc.symm

/-- OB-13: 3-class data_freshness_ttl Fail-Closed gate for stale operational slices and expired catalogs. -/
theorem ob13_three_class_freshness_fail_closed (fc : FreshnessCheck) :
    (fc.fclass = .operational_olap_slice → fc.max_age_sec < fc.slice_age_sec →
      freshnessAllowed fc = false) ∧
    (fc.fclass = .normative_catalog →
      (fc.now_epoch < fc.valid_from_epoch ∨ fc.valid_to_epoch < fc.now_epoch) →
      freshnessAllowed fc = false) ∧
    (fc.fclass = .historical_archive_pre_1917 →
      (fc.sha256_valid = false ∨ fc.urn_valid = false) →
      freshnessAllowed fc = false) := by
  refine ⟨?_, ?_, ?_⟩
  · intro hc hstale
    simp [freshnessAllowed, hc]
    omega
  · intro hc hout
    simp [freshnessAllowed, hc]
    omega
  · intro hc hbad
    rcases hbad with hs | hu
    · simp [freshnessAllowed, hc, hs]
    · simp [freshnessAllowed, hc, hu]

/-- OB-14: Experiment passport DoS quota (n_trials in [1000, 10000]) and non-zero seed enforcement. -/
theorem ob14_experiment_passport_quota_and_seed (p : ExperimentPassportState)
    (h : passportValid p = true) :
    minMcTrials <= p.n_trials ∧ p.n_trials <= maxMcTrials ∧
    p.seed_nonzero = true ∧ p.input_sha256_valid = true ∧ p.profile_sha256_valid = true := by
  simp [passportValid] at h
  exact ⟨h.1.1.1.1.1, h.1.1.1.1.2, h.1.1.1.2, h.1.1.2, h.1.2⟩

/-- OB-15: Recalibration guard — growing NO_NORM share cannot reduce p95 estimate. -/
theorem ob15_recalibration_no_p95_underestimation (p : ExperimentPassportState)
    (h : passportValid p = true)
    (hgrow : p.prev_no_norm_share_bp < p.new_no_norm_share_bp) :
    p.prev_p95_days <= p.new_p95_days := by
  simp [passportValid] at h
  have hguard := h.2
  rcases hguard with hnotgrow | hp95
  · omega
  · exact hp95

end FrontierDoc.Formal.OlapBalance
