//// Shared wire contracts for Wave 2.2 Merkle Audit Receipts and 152-FZ Server-Side DLP Gate.
//// Strictly additive over Wave 2.1a (ADR-012): no physical deletion or AI e-signature event kinds exist.

import gleam/dynamic/decode
import gleam/json
import gleam/string

pub type AuditEventKind {
  DocumentArchived
  DocumentRestored
  RoleChanged
  MemberAdded
  MemberRemoved
  GroupArchived
  AiAdminExecuted
  AssistantQueryAudited
}

pub type MerkleAuditReceipt {
  MerkleAuditReceipt(
    log_size: Int,
    leaf_index: Int,
    leaf_hash_hex: String,
    root_hash_hex: String,
    event_kind: AuditEventKind,
  )
}

pub type DlpGateStatus {
  DlpGateStatus(
    pii_tokenized: Bool,
    redacted_count: Int,
    raw_pii_remaining: Int,
    session_bound: Bool,
  )
}

pub fn to_wire_event_kind(kind: AuditEventKind) -> String {
  case kind {
    DocumentArchived -> "document_archived"
    DocumentRestored -> "document_restored"
    RoleChanged -> "role_changed"
    MemberAdded -> "member_added"
    MemberRemoved -> "member_removed"
    GroupArchived -> "group_archived"
    AiAdminExecuted -> "ai_admin_executed"
    AssistantQueryAudited -> "assistant_query_audited"
  }
}

pub fn from_wire_event_kind(raw: String) -> Result(AuditEventKind, Nil) {
  case raw {
    "document_archived" -> Ok(DocumentArchived)
    "document_restored" -> Ok(DocumentRestored)
    "role_changed" -> Ok(RoleChanged)
    "member_added" -> Ok(MemberAdded)
    "member_removed" -> Ok(MemberRemoved)
    "group_archived" -> Ok(GroupArchived)
    "ai_admin_executed" -> Ok(AiAdminExecuted)
    "assistant_query_audited" -> Ok(AssistantQueryAudited)
    _ -> Error(Nil)
  }
}

pub fn is_safe_for_llm(status: DlpGateStatus) -> Bool {
  status.pii_tokenized
  && status.raw_pii_remaining == 0
  && status.session_bound
  && status.redacted_count >= 0
}

pub fn is_valid_receipt(receipt: MerkleAuditReceipt) -> Bool {
  receipt.log_size > 0
  && receipt.leaf_index >= 0
  && receipt.leaf_index < receipt.log_size
  && string.length(receipt.leaf_hash_hex) == 64
  && string.length(receipt.root_hash_hex) == 64
}

pub fn encode_dlp_status(status: DlpGateStatus) -> String {
  json.object([
    #("pii_tokenized", json.bool(status.pii_tokenized)),
    #("redacted_count", json.int(status.redacted_count)),
    #("raw_pii_remaining", json.int(status.raw_pii_remaining)),
    #("session_bound", json.bool(status.session_bound)),
  ])
  |> json.to_string
}

pub fn decode_dlp_status(raw_json: String) -> Result(DlpGateStatus, Nil) {
  let dec = {
    use tok <- decode.field("pii_tokenized", decode.bool)
    use cnt <- decode.field("redacted_count", decode.int)
    use rem <- decode.field("raw_pii_remaining", decode.int)
    use bound <- decode.field("session_bound", decode.bool)
    decode.success(DlpGateStatus(
      pii_tokenized: tok,
      redacted_count: cnt,
      raw_pii_remaining: rem,
      session_bound: bound,
    ))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(v) -> Ok(v)
    Error(_) -> Error(Nil)
  }
}

pub fn encode_merkle_receipt(receipt: MerkleAuditReceipt) -> String {
  json.object([
    #("log_size", json.int(receipt.log_size)),
    #("leaf_index", json.int(receipt.leaf_index)),
    #("leaf_hash_hex", json.string(receipt.leaf_hash_hex)),
    #("root_hash_hex", json.string(receipt.root_hash_hex)),
    #("event_kind", json.string(to_wire_event_kind(receipt.event_kind))),
  ])
  |> json.to_string
}

pub fn decode_merkle_receipt(
  raw_json: String,
) -> Result(MerkleAuditReceipt, Nil) {
  let dec = {
    use log_size <- decode.field("log_size", decode.int)
    use leaf_index <- decode.field("leaf_index", decode.int)
    use leaf_hash_hex <- decode.field("leaf_hash_hex", decode.string)
    use root_hash_hex <- decode.field("root_hash_hex", decode.string)
    use event_kind_wire <- decode.field("event_kind", decode.string)
    decode.success(#(
      log_size,
      leaf_index,
      leaf_hash_hex,
      root_hash_hex,
      event_kind_wire,
    ))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(#(log_size, leaf_index, leaf_hash_hex, root_hash_hex, event_kind_wire)) ->
      case from_wire_event_kind(event_kind_wire) {
        Ok(event_kind) ->
          Ok(MerkleAuditReceipt(
            log_size: log_size,
            leaf_index: leaf_index,
            leaf_hash_hex: leaf_hash_hex,
            root_hash_hex: root_hash_hex,
            event_kind: event_kind,
          ))
        Error(_) -> Error(Nil)
      }
    Error(_) -> Error(Nil)
  }
}

/// Wire identifier for the AI risk-flag audit event (63-FZ: event only, never a DocStatus).
pub const ai_risk_flagged_wire_event = "ai_risk_flagged"

/// Returns True iff the wire audit event is recognized and strictly non-signing / non-deleting.
pub fn is_non_signing_audit_event(wire: String) -> Bool {
  case wire == ai_risk_flagged_wire_event {
    True -> True
    False ->
      case from_wire_event_kind(wire) {
        Ok(_) -> True
        Error(_) -> False
      }
  }
}
