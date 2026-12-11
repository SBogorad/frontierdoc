//// Wave 2.3a Live co-editing wire contracts and bounded BEAM coordinator lease guards (ADR-012 §5.1).
//// Strictly additive: never mutates Signed/Archived documents, forbids AI e-signature in Live sessions,
//// enforces optimistic concurrency (base_revision == current_revision), and bounds coordinator TTL <= 300s.

import frontierdoc_shared_contracts/documents
import gleam/dynamic/decode
import gleam/json
import gleam/string

pub const max_coordinator_ttl_seconds = 300

pub type LivePresenceStatus {
  Active
  Idle
  Disconnected
}

pub type EditLease {
  EditLease(
    doc_id: String,
    holder_actor_id: String,
    base_revision: Int,
    ttl_seconds: Int,
    max_ttl_seconds: Int,
  )
}

pub type LivePatchEnvelope {
  LivePatchEnvelope(
    doc_id: String,
    actor_id: String,
    base_revision: Int,
    patch_sha256: String,
    doc_status: documents.DocStatus,
    is_ai_signature: Bool,
  )
}

pub fn to_wire_presence(status: LivePresenceStatus) -> String {
  case status {
    Active -> "active"
    Idle -> "idle"
    Disconnected -> "disconnected"
  }
}

pub fn from_wire_presence(raw: String) -> Result(LivePresenceStatus, Nil) {
  case raw {
    "active" -> Ok(Active)
    "idle" -> Ok(Idle)
    "disconnected" -> Ok(Disconnected)
    _ -> Error(Nil)
  }
}

pub fn doc_status_to_wire(status: documents.DocStatus) -> String {
  case status {
    documents.Draft -> "draft"
    documents.InReview -> "in_review"
    documents.Signed -> "signed"
    documents.Archived -> "archived"
  }
}

pub fn doc_status_from_wire(raw: String) -> Result(documents.DocStatus, Nil) {
  case raw {
    "draft" -> Ok(documents.Draft)
    "in_review" -> Ok(documents.InReview)
    "signed" -> Ok(documents.Signed)
    "archived" -> Ok(documents.Archived)
    _ -> Error(Nil)
  }
}

pub fn is_valid_lease(lease: EditLease) -> Bool {
  !string.is_empty(lease.doc_id)
  && !string.is_empty(lease.holder_actor_id)
  && lease.base_revision >= 0
  && lease.ttl_seconds > 0
  && lease.ttl_seconds <= lease.max_ttl_seconds
  && lease.max_ttl_seconds <= max_coordinator_ttl_seconds
}

pub fn can_apply_live_patch(
  patch: LivePatchEnvelope,
  current_revision: Int,
) -> Bool {
  let status_mutable = case patch.doc_status {
    documents.Draft | documents.InReview -> True
    documents.Signed | documents.Archived -> False
  }
  status_mutable
  && !patch.is_ai_signature
  && patch.base_revision == current_revision
  && !string.is_empty(patch.doc_id)
  && !string.is_empty(patch.actor_id)
  && string.length(patch.patch_sha256) == 64
}

pub fn encode_edit_lease(lease: EditLease) -> String {
  json.object([
    #("doc_id", json.string(lease.doc_id)),
    #("holder_actor_id", json.string(lease.holder_actor_id)),
    #("base_revision", json.int(lease.base_revision)),
    #("ttl_seconds", json.int(lease.ttl_seconds)),
    #("max_ttl_seconds", json.int(lease.max_ttl_seconds)),
  ])
  |> json.to_string
}

pub fn decode_edit_lease(raw_json: String) -> Result(EditLease, Nil) {
  let dec = {
    use doc_id <- decode.field("doc_id", decode.string)
    use holder_actor_id <- decode.field("holder_actor_id", decode.string)
    use base_revision <- decode.field("base_revision", decode.int)
    use ttl_seconds <- decode.field("ttl_seconds", decode.int)
    use max_ttl_seconds <- decode.field("max_ttl_seconds", decode.int)
    decode.success(EditLease(
      doc_id: doc_id,
      holder_actor_id: holder_actor_id,
      base_revision: base_revision,
      ttl_seconds: ttl_seconds,
      max_ttl_seconds: max_ttl_seconds,
    ))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(v) -> Ok(v)
    Error(_) -> Error(Nil)
  }
}

pub fn encode_live_patch(patch: LivePatchEnvelope) -> String {
  json.object([
    #("doc_id", json.string(patch.doc_id)),
    #("actor_id", json.string(patch.actor_id)),
    #("base_revision", json.int(patch.base_revision)),
    #("patch_sha256", json.string(patch.patch_sha256)),
    #("doc_status", json.string(doc_status_to_wire(patch.doc_status))),
    #("is_ai_signature", json.bool(patch.is_ai_signature)),
  ])
  |> json.to_string
}

pub fn decode_live_patch(raw_json: String) -> Result(LivePatchEnvelope, Nil) {
  let dec = {
    use doc_id <- decode.field("doc_id", decode.string)
    use actor_id <- decode.field("actor_id", decode.string)
    use base_revision <- decode.field("base_revision", decode.int)
    use patch_sha256 <- decode.field("patch_sha256", decode.string)
    use status_wire <- decode.field("doc_status", decode.string)
    use is_ai_signature <- decode.field("is_ai_signature", decode.bool)
    decode.success(#(
      doc_id,
      actor_id,
      base_revision,
      patch_sha256,
      status_wire,
      is_ai_signature,
    ))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(#(
      doc_id,
      actor_id,
      base_revision,
      patch_sha256,
      status_wire,
      is_ai_signature,
    )) ->
      case doc_status_from_wire(status_wire) {
        Ok(doc_status) ->
          Ok(LivePatchEnvelope(
            doc_id: doc_id,
            actor_id: actor_id,
            base_revision: base_revision,
            patch_sha256: patch_sha256,
            doc_status: doc_status,
            is_ai_signature: is_ai_signature,
          ))
        Error(_) -> Error(Nil)
      }
    Error(_) -> Error(Nil)
  }
}
