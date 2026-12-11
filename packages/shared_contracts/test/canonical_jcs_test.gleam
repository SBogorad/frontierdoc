import frontierdoc_shared_contracts/canonical_jcs.{
  CrdtMerkleCommitEnvelope, DuplicateObjectKey, EmptyDelegator, EmptyDocId,
  InvalidRevisionDigest, JcsArray, JcsBool, JcsInt, JcsNull, JcsObject,
  JcsString, canonicalize_crdt_commit, canonicalize_jcs,
}
import frontierdoc_shared_contracts/external_agent.{HumanUser}
import gleam/string
import gleeunit/should

const rev_a = "1111111111111111111111111111111111111111111111111111111111111111"

const state_b = "2222222222222222222222222222222222222222222222222222222222222222"

pub fn jcs_key_sorting_is_order_independent_test() {
  let obj1 =
    JcsObject([
      #("z", JcsInt(1)),
      #("a", JcsBool(True)),
      #("m", JcsNull),
    ])
  let obj2 =
    JcsObject([
      #("m", JcsNull),
      #("z", JcsInt(1)),
      #("a", JcsBool(True)),
    ])

  let expected = Ok("{\"a\":true,\"m\":null,\"z\":1}")
  canonicalize_jcs(obj1) |> should.equal(expected)
  canonicalize_jcs(obj2) |> should.equal(expected)
}

pub fn jcs_nested_objects_and_arrays_deterministic_test() {
  let nested1 =
    JcsObject([
      #("ops", JcsArray([JcsInt(2), JcsInt(1)])),
      #("meta", JcsObject([#("b", JcsString("x")), #("a", JcsString("y"))])),
    ])
  let nested2 =
    JcsObject([
      #("meta", JcsObject([#("a", JcsString("y")), #("b", JcsString("x"))])),
      #("ops", JcsArray([JcsInt(2), JcsInt(1)])),
    ])

  canonicalize_jcs(nested1) |> should.equal(canonicalize_jcs(nested2))
}

pub fn jcs_rejects_duplicate_object_keys_fail_closed_test() {
  let dup =
    JcsObject([
      #("amount", JcsInt(100)),
      #("amount", JcsInt(999999)),
    ])
  canonicalize_jcs(dup) |> should.equal(Error(DuplicateObjectKey("amount")))
}

pub fn jcs_escapes_quotes_and_newlines_test() {
  canonicalize_jcs(JcsString("line1\n\"quoted\""))
  |> should.equal(Ok("\"line1\\n\\\"quoted\\\"\""))
}

pub fn crdt_merkle_commit_canonicalization_passes_test() {
  let env =
    CrdtMerkleCommitEnvelope(
      doc_id: "doc-s01-77",
      base_revision_sha256: rev_a,
      crdt_state_digest_sha256: state_b,
      payload: JcsObject([#("title", JcsString("Приказ")), #("rev", JcsInt(2))]),
      actor_type: HumanUser,
      delegated_by: "user-7",
    )
  case canonicalize_crdt_commit(env) {
    Ok(s) -> {
      string.contains(s, "frontierdoc_crdt_merkle_commit_v1") |> should.be_true
      string.contains(s, "\"rev\":2,\"title\":\"Приказ\"")
      |> should.be_true
    }
    Error(_) -> should.fail()
  }
}

pub fn crdt_merkle_commit_rejects_bad_digest_and_empty_ids_test() {
  let base =
    CrdtMerkleCommitEnvelope(
      doc_id: "",
      base_revision_sha256: rev_a,
      crdt_state_digest_sha256: state_b,
      payload: JcsNull,
      actor_type: HumanUser,
      delegated_by: "user-7",
    )
  canonicalize_crdt_commit(base) |> should.equal(Error(EmptyDocId))

  canonicalize_crdt_commit(
    CrdtMerkleCommitEnvelope(..base, doc_id: "doc-1", delegated_by: ""),
  )
  |> should.equal(Error(EmptyDelegator))

  canonicalize_crdt_commit(
    CrdtMerkleCommitEnvelope(..base, doc_id: "doc-1", base_revision_sha256: "bad"),
  )
  |> should.equal(Error(InvalidRevisionDigest))
}
