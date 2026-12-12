import frontierdoc_shared_contracts/canonical_jcs.{
  DuplicateObjectKey, JcsInt, JcsObject, JcsString,
}
import frontierdoc_shared_contracts/external_agent.{HumanUser}
import frontierdoc_shared_contracts/live_crdt_commit.{
  DeleteBlockDraft, InsertBlock, JcsCanonicalizationFailed, NoPendingOpsToCommit,
  UpdateBlock, apply_live_crdt_ops, commit_live_session, init_live_session,
  record_s16_manual_override, resolve_s16_collision,
}
import gleam/option.{Some}
import gleam/string
import gleeunit/should

const rev_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

const crdt_digest_b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

pub fn live_typing_stream_produces_strictly_zero_wal_entries_test() {
  let assert Ok(session) = init_live_session("doc-w23-1", rev_a, 12)
  let after_typing =
    apply_live_crdt_ops(session, [
      InsertBlock("blk-1", "Пункт 1"),
      UpdateBlock("blk-1", "Пункт 1.1"),
      DeleteBlockDraft("blk-temp"),
    ])
  after_typing.pending_ops_count |> should.equal(3)
  after_typing.wal_entries_count |> should.equal(12)
}

pub fn explicit_commit_produces_strictly_one_wal_entry_with_rfc8785_test() {
  let assert Ok(session) = init_live_session("doc-w23-2", rev_a, 5)
  let typed = apply_live_crdt_ops(session, [InsertBlock("blk-1", "Текст")])
  let payload =
    JcsObject([#("z_clause", JcsInt(2)), #("a_title", JcsString("Редакция"))])

  let assert Ok(#(next_state, receipt)) =
    commit_live_session(typed, crdt_digest_b, payload, HumanUser, "user-42")

  receipt.wal_entries_before |> should.equal(5)
  receipt.wal_entries_after |> should.equal(6)
  receipt.wal_delta |> should.equal(1)
  receipt.committed_ops_count |> should.equal(1)
  next_state.wal_entries_count |> should.equal(6)
  next_state.pending_ops_count |> should.equal(0)
  next_state.last_wal_canonical_jcs
  |> should.equal(Some(receipt.canonical_jcs_payload))
  string.contains(
    receipt.canonical_jcs_payload,
    "\"a_title\":\"Редакция\",\"z_clause\":2",
  )
  |> should.be_true
}

pub fn commit_is_byte_identical_regardless_of_key_order_test() {
  let assert Ok(s1) = init_live_session("doc-w23-3", rev_a, 1)
  let assert Ok(s2) = init_live_session("doc-w23-3", rev_a, 1)
  let t1 = apply_live_crdt_ops(s1, [InsertBlock("b", "x")])
  let t2 = apply_live_crdt_ops(s2, [InsertBlock("b", "x")])

  let p1 = JcsObject([#("b", JcsInt(2)), #("a", JcsInt(1))])
  let p2 = JcsObject([#("a", JcsInt(1)), #("b", JcsInt(2))])

  let assert Ok(#(_, r1)) =
    commit_live_session(t1, crdt_digest_b, p1, HumanUser, "user-1")
  let assert Ok(#(_, r2)) =
    commit_live_session(t2, crdt_digest_b, p2, HumanUser, "user-1")

  r1.canonical_jcs_payload |> should.equal(r2.canonical_jcs_payload)
}

pub fn commit_rejects_zero_pending_ops_test() {
  let assert Ok(session) = init_live_session("doc-w23-4", rev_a, 3)
  let payload = JcsObject([#("a", JcsInt(1))])

  commit_live_session(session, crdt_digest_b, payload, HumanUser, "user-1")
  |> should.equal(Error(NoPendingOpsToCommit))
}

pub fn commit_rejects_duplicate_jcs_keys_fail_closed_test() {
  let assert Ok(session) = init_live_session("doc-w23-5", rev_a, 3)
  let typed = apply_live_crdt_ops(session, [InsertBlock("b", "x")])
  let bad_payload = JcsObject([#("k", JcsInt(1)), #("k", JcsInt(2))])

  commit_live_session(typed, crdt_digest_b, bad_payload, HumanUser, "user-1")
  |> should.equal(Error(JcsCanonicalizationFailed(DuplicateObjectKey("k"))))
}

pub fn s16_human_override_unconditionally_wins_and_keeps_diff_merge_test() {
  let assert Ok(res) =
    resolve_s16_collision(
      "delivery_term_days",
      "14 рабочих дней (ручная правка)",
      "30 календарных дней (автоимпорт)",
      7,
    )

  res.active_value |> should.equal("14 рабочих дней (ручная правка)")
  res.human_override_value |> should.equal("14 рабочих дней (ручная правка)")
  res.auto_import_value |> should.equal("30 календарных дней (автоимпорт)")
  res.human_override_preserved |> should.be_true
  res.diff_merge_available |> should.be_true
}

pub fn recording_s16_override_preserves_wal_isolation_test() {
  let assert Ok(session) = init_live_session("doc-w23-6", rev_a, 9)
  let assert Ok(res) =
    resolve_s16_collision("penalty_rate", "0.1%", "0.5%", 2)
  let updated = record_s16_manual_override(session, res)

  updated.wal_entries_count |> should.equal(9)
  updated.s16_overrides |> should.equal([res])
}
