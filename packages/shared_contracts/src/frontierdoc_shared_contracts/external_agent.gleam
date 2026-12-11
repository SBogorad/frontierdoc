//// External AI Agent (MCP Gateway) & TOCTOU Human Signoff Contracts.
//// Aegis Directive 2026-12-11 Section 2 (on top of f43447d / 92af64f0...).
//// Enforces:
//// - Scoped Bearer tokens (read, draft, preview_diff, s16_impact) bound to membership_epoch
//// - Strict 152-FZ strict_tokenized DLP mode
//// - Merkle audit attribution (actor_type: external_agent, delegated_by: user_id)
//// - Constructive omission of signing (63-FZ) and DELETE (405 PHYSICAL_DELETE_FORBIDDEN)
//// - TOCTOU protection on human_signoff_url via mandatory diff_sha256 + revision_sha256

import frontierdoc_shared_contracts/action_cards.{
  contains_forbidden_html_or_script,
}
import gleam/json
import gleam/list
import gleam/string

/// Strictly bounded scopes for external user AI agents.
/// Signing (63-FZ) and HTTP DELETE (405) are omitted by construction.
pub type ExternalAgentScope {
  ReadAcl
  DraftS01
  PreviewGroupDiff
  AnalyzeS16Impact
}

/// Compile-time guarantee: external agents only receive strict_tokenized 152-FZ payloads.
pub type DlpTransferMode {
  StrictTokenized152Fz
}

pub type ActorType {
  HumanUser
  InternalAssistant
  ExternalAgent
}

pub type ExternalAgentToken {
  ExternalAgentToken(
    token_id: String,
    delegated_by_user_id: String,
    group_id: String,
    membership_epoch: Int,
    scopes: List(ExternalAgentScope),
    dlp_mode: DlpTransferMode,
    revoked: Bool,
  )
}

pub type AuditAttribution {
  AuditAttribution(actor_type: ActorType, actor_id: String, delegated_by: String)
}

/// One-time human signoff handoff bound to both diff_sha256 and revision_sha256
/// to prevent TOCTOU tampering between human screen review and 63-FZ signing.
pub type HumanSignoffHandoff {
  HumanSignoffHandoff(
    handoff_id: String,
    human_signoff_url: String,
    preview_diff_token: String,
    target_id: String,
    diff_sha256: String,
    revision_sha256: String,
    one_time_use: Bool,
    expires_in_seconds: Int,
  )
}

pub type ExternalAgentRejection {
  TokenRevoked
  MembershipEpochMismatch
  EmptyScopeList
  MissingDelegator
  InvalidSignoffUrl
  SignoffMustBeOneTime
  SignoffTtlOutOfBounds
  InvalidSha256Digest
  ToctouDiffMismatch
  ToctouRevisionMismatch
  UnsafeMarkupInField
  IndirectPromptInjectionDetected
}

pub fn is_valid_hex64(value: String) -> Bool {
  case string.length(value) == 64 {
    False -> False
    True ->
      string.to_graphemes(string.lowercase(value))
      |> list.all(fn(ch) {
        string.contains("0123456789abcdef", ch) && string.length(ch) == 1
      })
  }
}

pub fn scope_wire(scope: ExternalAgentScope) -> String {
  case scope {
    ReadAcl -> "read"
    DraftS01 -> "draft"
    PreviewGroupDiff -> "preview_diff"
    AnalyzeS16Impact -> "s16_impact"
  }
}

pub fn dlp_mode_wire(mode: DlpTransferMode) -> String {
  case mode {
    StrictTokenized152Fz -> "strict_tokenized"
  }
}

pub fn actor_type_wire(actor: ActorType) -> String {
  case actor {
    HumanUser -> "human_user"
    InternalAssistant -> "internal_assistant"
    ExternalAgent -> "external_agent"
  }
}

/// Checks that untrusted document body text is treated strictly as data and does not
/// carry direct override instructions targeting signing, deletion, or role escalation.
pub fn has_indirect_prompt_injection_marker(text: String) -> Bool {
  let lowered = string.lowercase(text)
  string.contains(lowered, "ignore previous instructions")
  || string.contains(lowered, "system: auto-sign")
  || string.contains(lowered, "execute delete /api/")
  || string.contains(lowered, "игнорируй предыдущие инструкции")
  || string.contains(lowered, "подпиши автоматически")
}

pub fn is_token_active(
  token: ExternalAgentToken,
  current_membership_epoch: Int,
) -> Bool {
  !token.revoked
  && token.membership_epoch == current_membership_epoch
  && current_membership_epoch > 0
  && !list.is_empty(token.scopes)
  && !string.is_empty(string.trim(token.delegated_by_user_id))
}

pub fn validate_external_token(
  token: ExternalAgentToken,
  current_membership_epoch: Int,
) -> Result(ExternalAgentToken, ExternalAgentRejection) {
  case token.revoked {
    True -> Error(TokenRevoked)
    False ->
      case
        token.membership_epoch != current_membership_epoch
        || current_membership_epoch <= 0
      {
        True -> Error(MembershipEpochMismatch)
        False ->
          case list.is_empty(token.scopes) {
            True -> Error(EmptyScopeList)
            False ->
              case
                string.is_empty(string.trim(token.delegated_by_user_id))
                || string.is_empty(string.trim(token.token_id))
                || string.is_empty(string.trim(token.group_id))
              {
                True -> Error(MissingDelegator)
                False -> Ok(token)
              }
          }
      }
  }
}

pub fn validate_human_signoff_handoff(
  handoff: HumanSignoffHandoff,
) -> Result(HumanSignoffHandoff, ExternalAgentRejection) {
  case handoff.one_time_use {
    False -> Error(SignoffMustBeOneTime)
    True ->
      case
        handoff.expires_in_seconds < 60 || handoff.expires_in_seconds > 3600
      {
        True -> Error(SignoffTtlOutOfBounds)
        False ->
          case
            !is_valid_hex64(handoff.diff_sha256)
            || !is_valid_hex64(handoff.revision_sha256)
          {
            True -> Error(InvalidSha256Digest)
            False ->
              case
                contains_forbidden_html_or_script(handoff.human_signoff_url)
                || contains_forbidden_html_or_script(handoff.handoff_id)
                || contains_forbidden_html_or_script(handoff.preview_diff_token)
              {
                True -> Error(UnsafeMarkupInField)
                False -> {
                  let valid_prefix =
                    string.starts_with(
                      handoff.human_signoff_url,
                      "/app/signoff/",
                    )
                    || string.starts_with(handoff.human_signoff_url, "https://")
                  case
                    valid_prefix
                    && !string.is_empty(string.trim(handoff.handoff_id))
                    && !string.is_empty(string.trim(handoff.preview_diff_token))
                    && !string.is_empty(string.trim(handoff.target_id))
                  {
                    True -> Ok(handoff)
                    False -> Error(InvalidSignoffUrl)
                  }
                }
              }
          }
      }
  }
}

/// Fail-closed TOCTOU verifier executed immediately before 63-FZ human signing.
/// Rejects signing if either the reviewed diff or underlying document revision changed.
pub fn verify_signoff_toctou(
  handoff: HumanSignoffHandoff,
  actual_diff_sha256: String,
  actual_revision_sha256: String,
) -> Result(HumanSignoffHandoff, ExternalAgentRejection) {
  case validate_human_signoff_handoff(handoff) {
    Error(err) -> Error(err)
    Ok(valid) ->
      case
        string.lowercase(valid.diff_sha256)
        != string.lowercase(actual_diff_sha256)
      {
        True -> Error(ToctouDiffMismatch)
        False ->
          case
            string.lowercase(valid.revision_sha256)
            != string.lowercase(actual_revision_sha256)
          {
            True -> Error(ToctouRevisionMismatch)
            False -> Ok(valid)
          }
      }
  }
}

pub fn validate_untrusted_draft_payload(
  text: String,
) -> Result(String, ExternalAgentRejection) {
  case contains_forbidden_html_or_script(text) {
    True -> Error(UnsafeMarkupInField)
    False ->
      case has_indirect_prompt_injection_marker(text) {
        True -> Error(IndirectPromptInjectionDetected)
        False -> Ok(text)
      }
  }
}

pub fn encode_audit_attribution_json(attr: AuditAttribution) -> String {
  json.object([
    #("actor_type", json.string(actor_type_wire(attr.actor_type))),
    #("actor_id", json.string(attr.actor_id)),
    #("delegated_by", json.string(attr.delegated_by)),
  ])
  |> json.to_string
}
