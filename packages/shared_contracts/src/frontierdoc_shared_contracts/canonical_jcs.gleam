//// RFC 8785 (JCS - JSON Canonicalization Scheme) deterministic serializer
//// for CRDT -> Merkle WAL commits (Wave 2.3 / Aegis Directive 2026-12-11 Section 2).
//// Guarantees byte-identical serialization regardless of object key arrival order.

import frontierdoc_shared_contracts/external_agent.{
  type ActorType, actor_type_wire, is_valid_hex64,
}
import gleam/int
import gleam/list
import gleam/string

pub type JcsValue {
  JcsNull
  JcsBool(Bool)
  JcsInt(Int)
  JcsString(String)
  JcsArray(List(JcsValue))
  JcsObject(List(#(String, JcsValue)))
}

pub type JcsError {
  DuplicateObjectKey(key: String)
  InvalidRevisionDigest
  EmptyDocId
  EmptyDelegator
}

pub type CrdtMerkleCommitEnvelope {
  CrdtMerkleCommitEnvelope(
    doc_id: String,
    base_revision_sha256: String,
    crdt_state_digest_sha256: String,
    payload: JcsValue,
    actor_type: ActorType,
    delegated_by: String,
  )
}

fn escape_jcs_string(raw: String) -> String {
  let escaped =
    raw
    |> string.replace("\\", "\\\\")
    |> string.replace("\"", "\\\"")
    |> string.replace("\n", "\\n")
    |> string.replace("\r", "\\r")
    |> string.replace("\t", "\\t")
  "\"" <> escaped <> "\""
}

fn check_sorted_no_duplicates(
  entries: List(#(String, JcsValue)),
) -> Result(Nil, JcsError) {
  case entries {
    [] -> Ok(Nil)
    [_] -> Ok(Nil)
    [#(k1, _), #(k2, v2), ..rest] ->
      case k1 == k2 {
        True -> Error(DuplicateObjectKey(k1))
        False -> check_sorted_no_duplicates([#(k2, v2), ..rest])
      }
  }
}

/// Deterministic RFC 8785 canonical JSON serialization (fail-closed on duplicate keys).
pub fn canonicalize_jcs(value: JcsValue) -> Result(String, JcsError) {
  case value {
    JcsNull -> Ok("null")
    JcsBool(True) -> Ok("true")
    JcsBool(False) -> Ok("false")
    JcsInt(n) -> Ok(int.to_string(n))
    JcsString(s) -> Ok(escape_jcs_string(s))
    JcsArray(items) ->
      case list.try_map(items, canonicalize_jcs) {
        Error(err) -> Error(err)
        Ok(encoded_items) -> Ok("[" <> string.join(encoded_items, ",") <> "]")
      }
    JcsObject(entries) -> {
      let sorted =
        list.sort(entries, by: fn(a, b) { string.compare(a.0, b.0) })
      case check_sorted_no_duplicates(sorted) {
        Error(err) -> Error(err)
        Ok(Nil) ->
          case
            list.try_map(sorted, fn(pair) {
              case canonicalize_jcs(pair.1) {
                Error(err) -> Error(err)
                Ok(v_str) -> Ok(escape_jcs_string(pair.0) <> ":" <> v_str)
              }
            })
          {
            Error(err) -> Error(err)
            Ok(encoded_pairs) ->
              Ok("{" <> string.join(encoded_pairs, ",") <> "}")
          }
      }
    }
  }
}

/// Canonicalizes a CRDT -> Merkle commit envelope into a single RFC 8785 byte string
/// suitable for SHA-256 hashing and Merkle WAL leaf commitment.
pub fn canonicalize_crdt_commit(
  env: CrdtMerkleCommitEnvelope,
) -> Result(String, JcsError) {
  case string.is_empty(string.trim(env.doc_id)) {
    True -> Error(EmptyDocId)
    False ->
      case string.is_empty(string.trim(env.delegated_by)) {
        True -> Error(EmptyDelegator)
        False ->
          case
            !is_valid_hex64(env.base_revision_sha256)
            || !is_valid_hex64(env.crdt_state_digest_sha256)
          {
            True -> Error(InvalidRevisionDigest)
            False ->
              canonicalize_jcs(
                JcsObject([
                  #("schema", JcsString("frontierdoc_crdt_merkle_commit_v1")),
                  #("doc_id", JcsString(env.doc_id)),
                  #(
                    "base_revision_sha256",
                    JcsString(string.lowercase(env.base_revision_sha256)),
                  ),
                  #(
                    "crdt_state_digest_sha256",
                    JcsString(string.lowercase(env.crdt_state_digest_sha256)),
                  ),
                  #("actor_type", JcsString(actor_type_wire(env.actor_type))),
                  #("delegated_by", JcsString(env.delegated_by)),
                  #("payload", env.payload),
                ]),
              )
          }
      }
  }
}
