//// Typed Generative UI (ActionCard) contracts for Personal AI Assistant and Group AI Admin.
//// Enforces 0 raw HTML / 0 innerHTML, 152-FZ DLP verification, and 63-FZ no-AI-auto-sign.

import frontierdoc_shared_contracts/documents.{
  type DocStatus, Archived, Draft, InReview, Signed,
}
import frontierdoc_shared_contracts/preview.{
  type PreviewDiff, is_valid_preview_diff,
}
import gleam/json
import gleam/list
import gleam/string

pub type ImpactLevel {
  DirectImpact
  DownstreamImpact
  ComplianceGateImpact
}

pub type S16ImpactNode {
  S16ImpactNode(
    node_id: String,
    title_ru: String,
    impact_level: ImpactLevel,
    has_human_gate: Bool,
  )
}

pub type ActionCardKind {
  S01DraftCard(
    doc_id: String,
    title_ru: String,
    target_status: DocStatus,
    summary_ru: String,
    requires_human_review: Bool,
    pii_redacted_count: Int,
  )
  GroupPermissionDiffCard(
    group_id: String,
    group_name_ru: String,
    preview: PreviewDiff,
    requires_admin_confirm: Bool,
  )
  S16ImpactSliceCard(
    doc_id: String,
    affected_nodes: List(S16ImpactNode),
    affected_edges_count: Int,
    requires_owner_review: Bool,
  )
}

/// Strictly bounded interactive card actions.
/// By construction (63-FZ / Legal Prohibition #1 and #3), signing and physical deletion actions are intentionally omitted.
pub type ActionCardAction {
  OpenDraftInEditor(doc_id: String)
  SubmitDraftForReview(doc_id: String)
  ConfirmGroupPermissionDiff(group_id: String, preview_diff_token: String)
  OpenS16Node(node_id: String)
  DismissCard
}

pub type ActionCardEnvelope {
  ActionCardEnvelope(
    card_id: String,
    card: ActionCardKind,
    allowed_actions: List(ActionCardAction),
    contains_raw_html: Bool,
    dlp_verified: Bool,
    audit_event_id: String,
  )
}

pub type ActionCardRejection {
  RawHtmlForbidden
  DlpNotVerified
  AiAutoSignForbidden63Fz
  AiArchiveForbidden
  HumanReviewRequired
  AdminConfirmRequired
  InvalidPreviewDiff
  EmptyImpactSlice
  NegativeCounter
  EmptyIdentifier
}

pub fn contains_forbidden_html_or_script(text: String) -> Bool {
  let lowered = string.lowercase(text)
  string.contains(lowered, "<")
  || string.contains(lowered, ">")
  || string.contains(lowered, "javascript:")
  || string.contains(lowered, "onerror=")
  || string.contains(lowered, "onload=")
  || string.contains(lowered, "innerhtml")
}

fn any_impact_node_unsafe(nodes: List(S16ImpactNode)) -> Bool {
  list.any(nodes, fn(node) {
    string.is_empty(string.trim(node.node_id))
    || string.is_empty(string.trim(node.title_ru))
    || contains_forbidden_html_or_script(node.node_id)
    || contains_forbidden_html_or_script(node.title_ru)
  })
}

pub fn validate_action_card(
  envelope: ActionCardEnvelope,
) -> Result(ActionCardEnvelope, ActionCardRejection) {
  case envelope.contains_raw_html {
    True -> Error(RawHtmlForbidden)
    False ->
      case envelope.dlp_verified {
        False -> Error(DlpNotVerified)
        True ->
          case
            string.is_empty(string.trim(envelope.card_id))
            || string.is_empty(string.trim(envelope.audit_event_id))
          {
            True -> Error(EmptyIdentifier)
            False ->
              case
                contains_forbidden_html_or_script(envelope.card_id)
                || contains_forbidden_html_or_script(envelope.audit_event_id)
              {
                True -> Error(RawHtmlForbidden)
                False -> validate_card_kind(envelope)
              }
          }
      }
  }
}

fn validate_card_kind(
  envelope: ActionCardEnvelope,
) -> Result(ActionCardEnvelope, ActionCardRejection) {
  case envelope.card {
    S01DraftCard(
      doc_id,
      title_ru,
      target_status,
      summary_ru,
      requires_human_review,
      pii_redacted_count,
    ) ->
      case target_status {
        Signed -> Error(AiAutoSignForbidden63Fz)
        Archived -> Error(AiArchiveForbidden)
        Draft | InReview ->
          case requires_human_review {
            False -> Error(HumanReviewRequired)
            True ->
              case pii_redacted_count < 0 {
                True -> Error(NegativeCounter)
                False ->
                  case
                    string.is_empty(string.trim(doc_id))
                    || string.is_empty(string.trim(title_ru))
                  {
                    True -> Error(EmptyIdentifier)
                    False ->
                      case
                        contains_forbidden_html_or_script(doc_id)
                        || contains_forbidden_html_or_script(title_ru)
                        || contains_forbidden_html_or_script(summary_ru)
                      {
                        True -> Error(RawHtmlForbidden)
                        False -> Ok(envelope)
                      }
                  }
              }
          }
      }

    GroupPermissionDiffCard(
      group_id,
      group_name_ru,
      preview,
      requires_admin_confirm,
    ) ->
      case requires_admin_confirm {
        False -> Error(AdminConfirmRequired)
        True ->
          case is_valid_preview_diff(preview) {
            False -> Error(InvalidPreviewDiff)
            True ->
              case
                string.is_empty(string.trim(group_id))
                || string.is_empty(string.trim(group_name_ru))
              {
                True -> Error(EmptyIdentifier)
                False ->
                  case
                    contains_forbidden_html_or_script(group_id)
                    || contains_forbidden_html_or_script(group_name_ru)
                    || contains_forbidden_html_or_script(preview.reason)
                  {
                    True -> Error(RawHtmlForbidden)
                    False -> Ok(envelope)
                  }
              }
          }
      }

    S16ImpactSliceCard(
      doc_id,
      affected_nodes,
      affected_edges_count,
      requires_owner_review,
    ) ->
      case requires_owner_review {
        False -> Error(HumanReviewRequired)
        True ->
          case affected_edges_count < 0 {
            True -> Error(NegativeCounter)
            False ->
              case list.is_empty(affected_nodes) {
                True -> Error(EmptyImpactSlice)
                False ->
                  case string.is_empty(string.trim(doc_id)) {
                    True -> Error(EmptyIdentifier)
                    False ->
                      case
                        contains_forbidden_html_or_script(doc_id)
                        || any_impact_node_unsafe(affected_nodes)
                      {
                        True -> Error(RawHtmlForbidden)
                        False -> Ok(envelope)
                      }
                  }
              }
          }
      }
  }
}

pub fn impact_level_wire(level: ImpactLevel) -> String {
  case level {
    DirectImpact -> "direct_impact"
    DownstreamImpact -> "downstream_impact"
    ComplianceGateImpact -> "compliance_gate_impact"
  }
}

pub fn card_kind_wire(card: ActionCardKind) -> String {
  case card {
    S01DraftCard(..) -> "s01_draft_card"
    GroupPermissionDiffCard(..) -> "group_permission_diff_card"
    S16ImpactSliceCard(..) -> "s16_impact_slice_card"
  }
}

pub fn action_wire(action: ActionCardAction) -> String {
  case action {
    OpenDraftInEditor(_) -> "open_draft_in_editor"
    SubmitDraftForReview(_) -> "submit_draft_for_review"
    ConfirmGroupPermissionDiff(_, _) -> "confirm_group_permission_diff"
    OpenS16Node(_) -> "open_s16_node"
    DismissCard -> "dismiss_card"
  }
}

pub fn card_title_ru(card: ActionCardKind) -> String {
  case card {
    S01DraftCard(..) -> "Черновик документа"
    GroupPermissionDiffCard(..) -> "Предпросмотр изменений прав группы"
    S16ImpactSliceCard(..) -> "Затронутые процессы и связи"
  }
}

pub fn encode_action_card_summary_json(envelope: ActionCardEnvelope) -> String {
  json.object([
    #("card_id", json.string(envelope.card_id)),
    #("card_kind", json.string(card_kind_wire(envelope.card))),
    #("title_ru", json.string(card_title_ru(envelope.card))),
    #("contains_raw_html", json.bool(envelope.contains_raw_html)),
    #("dlp_verified", json.bool(envelope.dlp_verified)),
    #("audit_event_id", json.string(envelope.audit_event_id)),
    #(
      "allowed_actions",
      json.array(envelope.allowed_actions, fn(act) {
        json.string(action_wire(act))
      }),
    ),
  ])
  |> json.to_string
}
