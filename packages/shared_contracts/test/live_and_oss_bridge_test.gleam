import frontierdoc_shared_contracts/audit
import frontierdoc_shared_contracts/documents
import frontierdoc_shared_contracts/live
import gleeunit/should

pub fn live_presence_wire_roundtrip_test() {
  live.to_wire_presence(live.Active) |> should.equal("active")
  live.to_wire_presence(live.Idle) |> should.equal("idle")
  live.to_wire_presence(live.Disconnected) |> should.equal("disconnected")
  live.from_wire_presence("active") |> should.equal(Ok(live.Active))
  live.from_wire_presence("idle") |> should.equal(Ok(live.Idle))
  live.from_wire_presence("disconnected") |> should.equal(Ok(live.Disconnected))
  live.from_wire_presence("ghost") |> should.be_error
}

pub fn live_edit_lease_ttl_bounds_and_roundtrip_test() {
  let ok_lease =
    live.EditLease(
      doc_id: "doc-s01-100",
      holder_actor_id: "user-7",
      base_revision: 3,
      ttl_seconds: 120,
      max_ttl_seconds: 300,
    )
  live.is_valid_lease(ok_lease) |> should.be_true
  ok_lease
  |> live.encode_edit_lease
  |> live.decode_edit_lease
  |> should.equal(Ok(ok_lease))

  live.is_valid_lease(live.EditLease(..ok_lease, ttl_seconds: 0))
  |> should.be_false
  live.is_valid_lease(live.EditLease(..ok_lease, ttl_seconds: 301))
  |> should.be_false
  live.is_valid_lease(live.EditLease(..ok_lease, max_ttl_seconds: 301))
  |> should.be_false
}

pub fn live_patch_rejects_signed_and_archived_documents_test() {
  let hex64 =
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let base_patch =
    live.LivePatchEnvelope(
      doc_id: "doc-s01-100",
      actor_id: "user-7",
      base_revision: 4,
      patch_sha256: hex64,
      doc_status: documents.Draft,
      is_ai_signature: False,
    )
  live.can_apply_live_patch(base_patch, 4) |> should.be_true
  live.can_apply_live_patch(
    live.LivePatchEnvelope(..base_patch, doc_status: documents.InReview),
    4,
  )
  |> should.be_true
  live.can_apply_live_patch(
    live.LivePatchEnvelope(..base_patch, doc_status: documents.Signed),
    4,
  )
  |> should.be_false
  live.can_apply_live_patch(
    live.LivePatchEnvelope(..base_patch, doc_status: documents.Archived),
    4,
  )
  |> should.be_false
}

pub fn live_patch_rejects_ai_signature_and_stale_revision_test() {
  let hex64 =
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let base_patch =
    live.LivePatchEnvelope(
      doc_id: "doc-s01-100",
      actor_id: "user-7",
      base_revision: 4,
      patch_sha256: hex64,
      doc_status: documents.Draft,
      is_ai_signature: False,
    )
  live.can_apply_live_patch(
    live.LivePatchEnvelope(..base_patch, is_ai_signature: True),
    4,
  )
  |> should.be_false
  live.can_apply_live_patch(base_patch, 5) |> should.be_false
  live.can_apply_live_patch(
    live.LivePatchEnvelope(..base_patch, patch_sha256: "short"),
    4,
  )
  |> should.be_false
}

pub fn live_patch_json_roundtrip_and_reject_ai_review_status_test() {
  let hex64 =
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let patch =
    live.LivePatchEnvelope(
      doc_id: "doc-s01-100",
      actor_id: "user-7",
      base_revision: 4,
      patch_sha256: hex64,
      doc_status: documents.InReview,
      is_ai_signature: False,
    )
  patch
  |> live.encode_live_patch
  |> live.decode_live_patch
  |> should.equal(Ok(patch))

  live.doc_status_from_wire("ai_review") |> should.be_error
}

pub fn oss_bridge_dlp_to_merkle_receipt_contract_test() {
  let dlp =
    audit.DlpGateStatus(
      pii_tokenized: True,
      redacted_count: 2,
      raw_pii_remaining: 0,
      session_bound: True,
    )
  audit.is_safe_for_llm(dlp) |> should.be_true

  let receipt0 =
    audit.MerkleAuditReceipt(
      log_size: 1,
      leaf_index: 0,
      leaf_hash_hex: "6b633279f572e1c49bd1bd5602ea29abc8fccf922c49b481a5be88f274e2fe15",
      root_hash_hex: "6b633279f572e1c49bd1bd5602ea29abc8fccf922c49b481a5be88f274e2fe15",
      event_kind: audit.AssistantQueryAudited,
    )
  audit.is_valid_receipt(receipt0) |> should.be_true
  receipt0
  |> audit.encode_merkle_receipt
  |> audit.decode_merkle_receipt
  |> should.equal(Ok(receipt0))

  let receipt2 =
    audit.MerkleAuditReceipt(
      log_size: 3,
      leaf_index: 2,
      leaf_hash_hex: "9eef46f45ad3f302939cb2436d1f0060bbfac9bbffda520a26f77ac1e42b074b",
      root_hash_hex: "402c574d5f49a02c39a9511d1681c466f76c56dbbbc2a92184c57d07aeca0151",
      event_kind: audit.DocumentArchived,
    )
  audit.is_valid_receipt(receipt2) |> should.be_true
  audit.is_non_signing_audit_event("ai_risk_flagged") |> should.be_true
}
