import frontier_doc/document_registry
import frontier_doc/registry_types.{
  Allowed, Broadcasted, BrowserUnsigned, Cancelled, ContextSha256Mismatch, Denied,
  DocumentRecord, Draft, DryRunPrecheck, HumanVerified, InvalidAmountNegativeOrNan,
  InvalidBitemporalWindow, LegalHold, LegalHoldImmutable, LiveDispatch, Mchd003Required,
  NonBroadcastedChildInContext, Order, ParentLegalHoldBlocked, PiiRawDataForbidden,
  SignatoryNotHuman, Superseded, TerminalStatusImmutable, TransitionCommand,
}
import gleam/list
import gleam/option.{None, Some}
import gleeunit
import gleeunit/should

pub fn main() {
  gleeunit.main()
}

fn mk_doc(id: String, status, amt: Int, fp_hex: String) {
  let assert Ok(g) = registry_types.guid(id)
  let assert Ok(a) = registry_types.safe_amount(amt)
  let assert Ok(w) = registry_types.bitemporal_window(1700000000, 1800000000, 1700000001)
  let assert Ok(fp) = registry_types.mchd_fingerprint(fp_hex)
  let assert Ok(tok) = registry_types.pii_token("pii_tok_0123456789abcdef0123456789abcdef")
  DocumentRecord(
    doc_id: g,
    document_kind: Order,
    status: status,
    parent_doc_id: None,
    amount: a,
    window: w,
    mchd_003_fp: Some(fp),
    pii_token: tok,
  )
}

pub fn parent_context_filters_only_broadcasted_and_matches_golden_sha256_test() {
  let fp_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let parent = mk_doc("11111111-1111-4111-8111-111111111111", Broadcasted, 500000, fp_a)
  let c1 = mk_doc("22222222-2222-4222-8222-222222222222", Broadcasted, 150000, fp_a)
  let c2 = mk_doc("33333333-3333-4333-8333-333333333333", Broadcasted, 200000, fp_a)
  let c_cancelled = mk_doc("55555555-5555-4555-8555-555555555555", Cancelled, 999999, fp_a)
  let c_draft = mk_doc("66666666-6666-4666-8666-666666666666", Draft, 888888, fp_a)

  let assert Ok(ctx) =
    document_registry.build_parent_context(parent, [c2, c_cancelled, c1, c_draft])
  registry_types.parent_context_children(ctx) |> list.length |> should.equal(2)
  registry_types.parent_context_cumulative_amount(ctx)
  |> registry_types.amount_value
  |> should.equal(350000)
  registry_types.parent_context_sha256(ctx) |> should.equal("88c292bf4ee76c3c95c98afa5920b1b6d1bcb386a2feda5093dfc83f4b508eb0")

  document_registry.validate_context_children_strict([c1, c_cancelled])
  |> should.equal(
    Error([NonBroadcastedChildInContext(doc_id: "55555555-5555-4555-8555-555555555555", status: Cancelled)]),
  )
}

pub fn legal_hold_and_terminals_are_immutable_test() {
  let fp_b = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let hold_doc = mk_doc("44444444-4444-4444-8444-444444444444", LegalHold, 500000, fp_b)
  let assert Ok(ctx) = document_registry.build_parent_context(hold_doc, [])
  registry_types.parent_context_sha256(ctx) |> should.equal("c5d14cebfe00a2eeb58d0de3ca480ee153d3ac4f00e546c9ecd8829df84f5a87")

  let assert Ok(fp) = registry_types.mchd_fingerprint(fp_b)
  let cmd =
    TransitionCommand(
      command_id: "cmd-hold-exit",
      doc_id: hold_doc.doc_id,
      from_status: LegalHold,
      to_status: Broadcasted,
      actor_id: "owner",
      actor_trust_level: HumanVerified,
      mchd_003_fp: Some(fp),
      expected_context_sha256: registry_types.parent_context_sha256(ctx),
      execution_plane: LiveDispatch,
    )
  document_registry.evaluate_transition(hold_doc, ctx, cmd)
  |> should.equal(Denied(reasons: [LegalHoldImmutable]))

  let cancelled_doc = mk_doc("44444444-4444-4444-8444-444444444444", Cancelled, 500000, fp_b)
  let cmd_c = TransitionCommand(..cmd, from_status: Cancelled, to_status: Draft)
  document_registry.evaluate_transition(cancelled_doc, ctx, cmd_c)
  |> should.equal(Denied(reasons: [TerminalStatusImmutable(status: Cancelled)]))
}

pub fn draft_to_broadcasted_guards_and_context_sha256_test() {
  let fp_a = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let parent = mk_doc("11111111-1111-4111-8111-111111111111", Broadcasted, 500000, fp_a)
  let child_draft = mk_doc("77777777-7777-4777-8777-777777777777", Draft, 100000, fp_a)
  let assert Ok(ctx) = document_registry.build_parent_context(parent, [])
  let assert Ok(fp) = registry_types.mchd_fingerprint(fp_a)
  let sha = registry_types.parent_context_sha256(ctx)

  let ok_cmd =
    TransitionCommand(
      command_id: "cmd-bcast-ok",
      doc_id: child_draft.doc_id,
      from_status: Draft,
      to_status: Broadcasted,
      actor_id: "owner",
      actor_trust_level: HumanVerified,
      mchd_003_fp: Some(fp),
      expected_context_sha256: sha,
      execution_plane: DryRunPrecheck,
    )
  document_registry.evaluate_transition(child_draft, ctx, ok_cmd)
  |> should.equal(Allowed(next_status: Broadcasted, context_sha256: sha, requires_wal_commit: False))

  let bad_actor = TransitionCommand(..ok_cmd, actor_trust_level: BrowserUnsigned)
  document_registry.evaluate_transition(child_draft, ctx, bad_actor)
  |> should.equal(Denied(reasons: [SignatoryNotHuman]))

  let no_mchd = TransitionCommand(..ok_cmd, mchd_003_fp: None)
  document_registry.evaluate_transition(child_draft, ctx, no_mchd)
  |> should.equal(Denied(reasons: [Mchd003Required]))

  let bad_sha = TransitionCommand(..ok_cmd, expected_context_sha256: "0000000000000000000000000000000000000000000000000000000000000000")
  document_registry.evaluate_transition(child_draft, ctx, bad_sha)
  |> should.equal(Denied(reasons: [ContextSha256Mismatch(expected: "0000000000000000000000000000000000000000000000000000000000000000", actual: sha)]))

  let hold_parent = mk_doc("44444444-4444-4444-8444-444444444444", LegalHold, 500000, fp_a)
  let assert Ok(hold_ctx) = document_registry.build_parent_context(hold_parent, [])
  let hold_cmd = TransitionCommand(..ok_cmd, expected_context_sha256: registry_types.parent_context_sha256(hold_ctx))
  document_registry.evaluate_transition(child_draft, hold_ctx, hold_cmd)
  |> should.equal(Denied(reasons: [ParentLegalHoldBlocked]))
}

pub fn smart_constructors_reject_negative_amount_pii_and_bad_window_test() {
  registry_types.safe_amount(-1) |> should.equal(Error(InvalidAmountNegativeOrNan(raw_value: -1)))
  registry_types.pii_token("Иванов Иван Иванович") |> should.equal(Error(PiiRawDataForbidden))
  registry_types.bitemporal_window(2000, 2000, 10)
  |> should.equal(Error(InvalidBitemporalWindow(valid_from: 2000, valid_to: 2000)))
  let _ = Superseded
  Nil
}
