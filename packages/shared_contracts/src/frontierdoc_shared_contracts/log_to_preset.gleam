//// Wave 2.3 Log-to-Preset Compilation Contract (Futamura 1st Projection).
//// Aegis Directive 2026-12-11-dev-v0.1.0-aegis-directive-wave2-3-kickoff-archimedes-and-laplace Section 2.2.
//// Guarantees:
//// - Anonymized LLM trace schema (pattern_hash, frequency, avg_tokens, stability_bps)
//// - Strict 152-FZ privacy invariant: pii_leaks == 0
//// - Formalized threshold for compiling stable patterns into deterministic presets
//// - Constructive and wire-level prohibition of sign (63-FZ) and DELETE (HTTP 405)

import frontierdoc_shared_contracts/action_cards.{
  contains_forbidden_html_or_script,
}
import frontierdoc_shared_contracts/external_agent.{
  has_indirect_prompt_injection_marker, is_valid_hex64,
}
import gleam/list
import gleam/string

/// Strictly bounded deterministic preset operations.
/// Signing (63-FZ) and physical DELETE (HTTP 405) are omitted by construction.
pub type PresetStepKind {
  ExtractClauseMetadata
  ClassifyDocumentType
  BuildDiffSummary
  CheckS16Dependencies
  RouteForHumanReview
}

pub type AnonymizedLlmTrace {
  AnonymizedLlmTrace(
    pattern_hash: String,
    frequency: Int,
    avg_tokens: Int,
    stability_bps: Int,
    pii_leaks: Int,
    steps: List(PresetStepKind),
    redacted_template: String,
  )
}

pub type PresetCompilationPolicy {
  PresetCompilationPolicy(
    min_frequency: Int,
    min_stability_bps: Int,
    min_avg_tokens: Int,
  )
}

pub type DeterministicPreset {
  DeterministicPreset(
    preset_id: String,
    pattern_hash: String,
    steps: List(PresetStepKind),
    compiled_from_frequency: Int,
    stability_bps: Int,
    futamura_projection: Int,
    zero_pii_verified: Bool,
  )
}

pub type PresetCompilationError {
  InvalidPatternHash
  PiiLeakDetected152Fz
  InvalidStabilityBps
  NonPositiveAvgTokens
  EmptyStepList
  FrequencyBelowThreshold
  StabilityBelowThreshold
  ForbiddenSignOperation63Fz
  ForbiddenDeleteOperation405
  UnknownPresetStep
  UnsafeMarkupInTemplate
  IndirectPromptInjectionInTemplate
}

/// Default Futamura 1st-projection compilation threshold.
pub fn default_compilation_policy() -> PresetCompilationPolicy {
  PresetCompilationPolicy(
    min_frequency: 10,
    min_stability_bps: 9500,
    min_avg_tokens: 1,
  )
}

pub fn preset_step_wire(step: PresetStepKind) -> String {
  case step {
    ExtractClauseMetadata -> "extract_clause_metadata"
    ClassifyDocumentType -> "classify_document_type"
    BuildDiffSummary -> "build_diff_summary"
    CheckS16Dependencies -> "check_s16_dependencies"
    RouteForHumanReview -> "route_for_human_review"
  }
}

/// Fail-closed parser for wire step names.
/// Explicitly classifies sign (63-FZ) and DELETE (HTTP 405) as legal prohibitions.
pub fn parse_preset_step_wire(
  raw: String,
) -> Result(PresetStepKind, PresetCompilationError) {
  case string.lowercase(string.trim(raw)) {
    "extract_clause_metadata" -> Ok(ExtractClauseMetadata)
    "classify_document_type" -> Ok(ClassifyDocumentType)
    "build_diff_summary" -> Ok(BuildDiffSummary)
    "check_s16_dependencies" -> Ok(CheckS16Dependencies)
    "route_for_human_review" -> Ok(RouteForHumanReview)
    "sign" | "sign_document" | "auto_sign" | "sign_63fz" ->
      Error(ForbiddenSignOperation63Fz)
    "delete" | "http_delete" | "physical_delete" | "delete_document" ->
      Error(ForbiddenDeleteOperation405)
    _ -> Error(UnknownPresetStep)
  }
}

/// Validates anonymized trace structure and 152-FZ pii_leaks == 0 invariant.
pub fn validate_anonymized_trace(
  trace: AnonymizedLlmTrace,
) -> Result(AnonymizedLlmTrace, PresetCompilationError) {
  case !is_valid_hex64(trace.pattern_hash) {
    True -> Error(InvalidPatternHash)
    False ->
      case trace.pii_leaks != 0 {
        True -> Error(PiiLeakDetected152Fz)
        False ->
          case trace.stability_bps < 0 || trace.stability_bps > 10_000 {
            True -> Error(InvalidStabilityBps)
            False ->
              case trace.avg_tokens <= 0 {
                True -> Error(NonPositiveAvgTokens)
                False ->
                  case list.is_empty(trace.steps) {
                    True -> Error(EmptyStepList)
                    False ->
                      case
                        contains_forbidden_html_or_script(
                          trace.redacted_template,
                        )
                      {
                        True -> Error(UnsafeMarkupInTemplate)
                        False ->
                          case
                            has_indirect_prompt_injection_marker(
                              trace.redacted_template,
                            )
                          {
                            True -> Error(IndirectPromptInjectionInTemplate)
                            False -> Ok(trace)
                          }
                      }
                  }
              }
          }
      }
  }
}

/// Compiles a validated anonymized LLM trace into a deterministic preset
/// once frequency and stability thresholds are satisfied.
pub fn compile_trace_to_preset(
  trace: AnonymizedLlmTrace,
  policy: PresetCompilationPolicy,
) -> Result(DeterministicPreset, PresetCompilationError) {
  case validate_anonymized_trace(trace) {
    Error(err) -> Error(err)
    Ok(valid) ->
      case valid.frequency < policy.min_frequency {
        True -> Error(FrequencyBelowThreshold)
        False ->
          case valid.stability_bps < policy.min_stability_bps {
            True -> Error(StabilityBelowThreshold)
            False ->
              case valid.avg_tokens < policy.min_avg_tokens {
                True -> Error(NonPositiveAvgTokens)
                False -> {
                  let normalized_hash = string.lowercase(valid.pattern_hash)
                  Ok(DeterministicPreset(
                    preset_id: "preset_"
                      <> string.slice(normalized_hash, 0, 12),
                    pattern_hash: normalized_hash,
                    steps: valid.steps,
                    compiled_from_frequency: valid.frequency,
                    stability_bps: valid.stability_bps,
                    futamura_projection: 1,
                    zero_pii_verified: True,
                  ))
                }
              }
          }
      }
  }
}
