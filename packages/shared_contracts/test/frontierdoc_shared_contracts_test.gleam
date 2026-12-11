import frontierdoc_shared_contracts/audit
import frontierdoc_shared_contracts/commands
import frontierdoc_shared_contracts/documents
import frontierdoc_shared_contracts/envelope
import frontierdoc_shared_contracts/errors
import frontierdoc_shared_contracts/groups
import frontierdoc_shared_contracts/preview
import frontierdoc_shared_contracts/roles
import gleam/list
import gleam/string
import gleeunit
import gleeunit/should

pub fn main() {
  gleeunit.main()
}

pub fn all_nine_api_error_codes_roundtrip_and_ru_messages_test() {
  let all = [
    errors.PreviewTokenRequired,
    errors.PhysicalDeleteForbidden,
    errors.AiEsignatureForbidden,
    errors.PiiUntokenizedForbidden,
    errors.DocumentNotFound,
    errors.MembershipRevokedOrStale,
    errors.DelegationEscalationForbidden,
    errors.SignedDocumentImmutable,
    errors.PromotionVetoBlocked,
  ]
  list.length(all) |> should.equal(9)
  list.each(all, fn(code) {
    let wire = errors.to_wire_code(code)
    errors.from_wire_code(wire) |> should.equal(Ok(code))
    string.is_empty(errors.error_message_ru(code)) |> should.be_false
    let encoded = envelope.encode_error_envelope(code)
    envelope.decode_error_code(encoded) |> should.equal(Ok(code))
  })
  errors.http_status(errors.PhysicalDeleteForbidden) |> should.equal(405)
  errors.http_status(errors.DocumentNotFound) |> should.equal(404)
  errors.http_status(errors.PiiUntokenizedForbidden) |> should.equal(422)
}

pub fn rbac_delegation_monotonicity_test() {
  roles.can_delegate(roles.GroupAdmin, roles.Editor) |> should.be_true
  roles.can_delegate(roles.GroupAdmin, roles.GroupAdmin) |> should.be_true
  roles.can_delegate(roles.GroupAdmin, roles.Owner) |> should.be_false
  roles.can_delegate(roles.Viewer, roles.Member) |> should.be_false
}

pub fn forbidden_commands_rejected_at_wire_boundary_test() {
  commands.from_wire_command("delete_group") |> should.be_error
  commands.from_wire_command("ai_sign_document") |> should.be_error
  commands.from_wire_command("archive_group")
  |> should.equal(Ok(commands.ArchiveGroup))
  commands.is_critical_command(commands.RemoveMember) |> should.be_true
  commands.is_critical_command(commands.CreateGroup) |> should.be_false
}

pub fn s01_archive_route_uses_explicit_archive_path_test() {
  documents.archive_route_path("doc-42")
  |> should.equal("/api/s01/documents/doc-42/archive")
}

pub fn group_kind_wire_roundtrip_test() {
  groups.to_wire_group_kind(groups.ProjectGroup) |> should.equal("project")
  groups.to_wire_group_kind(groups.TrainingGroup) |> should.equal("training")
  groups.from_wire_group_kind("project") |> should.equal(Ok(groups.ProjectGroup))
  groups.from_wire_group_kind("training")
  |> should.equal(Ok(groups.TrainingGroup))
  groups.from_wire_group_kind("unknown") |> should.be_error
}

pub fn preview_diff_and_pii_tokenized_meta_roundtrip_test() {
  let diff =
    preview.PreviewDiff(
      preview_diff_token: "pdt_01",
      preview_diff_sha256: "abc123",
      reason: "role update",
    )
  preview.is_valid_preview_diff(diff) |> should.be_true
  diff
  |> preview.encode_preview_diff
  |> preview.decode_preview_diff
  |> should.equal(Ok(diff))

  let meta = preview.AssistantReplyMeta(pii_tokenized: True, redacted_count: 2)
  meta
  |> preview.encode_assistant_reply_meta
  |> preview.decode_assistant_reply_meta
  |> should.equal(Ok(meta))
}

pub fn canonical_group_admin_rejects_legacy_admin_alias_test() {
  roles.to_wire_role(roles.GroupAdmin) |> should.equal("group_admin")
  roles.from_wire_role("group_admin") |> should.equal(Ok(roles.GroupAdmin))
  roles.from_wire_role("admin") |> should.be_error
}

pub fn wave22_audit_event_kind_roundtrip_and_forbidden_reject_test() {
  let allowed = [
    audit.DocumentArchived,
    audit.DocumentRestored,
    audit.RoleChanged,
    audit.MemberAdded,
    audit.MemberRemoved,
    audit.GroupArchived,
    audit.AiAdminExecuted,
    audit.AssistantQueryAudited,
  ]
  list.length(allowed) |> should.equal(8)
  list.each(allowed, fn(kind) {
    kind
    |> audit.to_wire_event_kind
    |> audit.from_wire_event_kind
    |> should.equal(Ok(kind))
  })
  audit.from_wire_event_kind("document_deleted") |> should.be_error
  audit.from_wire_event_kind("ai_signed") |> should.be_error
}

pub fn wave22_dlp_gate_status_fail_closed_and_roundtrip_test() {
  let ok_status =
    audit.DlpGateStatus(
      pii_tokenized: True,
      redacted_count: 3,
      raw_pii_remaining: 0,
      session_bound: True,
    )
  audit.is_safe_for_llm(ok_status) |> should.be_true
  ok_status
  |> audit.encode_dlp_status
  |> audit.decode_dlp_status
  |> should.equal(Ok(ok_status))

  audit.is_safe_for_llm(audit.DlpGateStatus(
    pii_tokenized: False,
    redacted_count: 0,
    raw_pii_remaining: 0,
    session_bound: True,
  ))
  |> should.be_false

  audit.is_safe_for_llm(audit.DlpGateStatus(
    pii_tokenized: True,
    redacted_count: 2,
    raw_pii_remaining: 1,
    session_bound: True,
  ))
  |> should.be_false

  audit.is_safe_for_llm(audit.DlpGateStatus(
    pii_tokenized: True,
    redacted_count: 2,
    raw_pii_remaining: 0,
    session_bound: False,
  ))
  |> should.be_false
}

pub fn wave22_merkle_audit_receipt_roundtrip_and_bounds_test() {
  let hex64 =
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let receipt =
    audit.MerkleAuditReceipt(
      log_size: 7,
      leaf_index: 6,
      leaf_hash_hex: hex64,
      root_hash_hex: hex64,
      event_kind: audit.DocumentArchived,
    )
  audit.is_valid_receipt(receipt) |> should.be_true
  receipt
  |> audit.encode_merkle_receipt
  |> audit.decode_merkle_receipt
  |> should.equal(Ok(receipt))

  audit.is_valid_receipt(audit.MerkleAuditReceipt(
    log_size: 7,
    leaf_index: 7,
    leaf_hash_hex: hex64,
    root_hash_hex: hex64,
    event_kind: audit.DocumentArchived,
  ))
  |> should.be_false

  audit.is_valid_receipt(audit.MerkleAuditReceipt(
    log_size: 7,
    leaf_index: 0,
    leaf_hash_hex: "short",
    root_hash_hex: hex64,
    event_kind: audit.DocumentArchived,
  ))
  |> should.be_false
}

pub fn wave22_merkle_receipt_rejects_forbidden_wire_event_kind_test() {
  let forged =
    "{\"log_size\":1,\"leaf_index\":0,\"leaf_hash_hex\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\",\"root_hash_hex\":\"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef\",\"event_kind\":\"document_deleted\"}"
  audit.decode_merkle_receipt(forged) |> should.be_error
}

pub fn wave22_ai_risk_flagged_is_non_signing_audit_event_test() {
  audit.ai_risk_flagged_wire_event |> should.equal("ai_risk_flagged")
  audit.is_non_signing_audit_event("ai_risk_flagged") |> should.be_true
  audit.is_non_signing_audit_event("document_archived") |> should.be_true
  audit.is_non_signing_audit_event("ai_signed") |> should.be_false
  audit.is_non_signing_audit_event("document_deleted") |> should.be_false
}
