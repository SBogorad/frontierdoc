// Layer II S-01 DocumentRegistry engine (DEC-002):
// - Strict broadcasted-only ParentContext builder with canonical SHA-256 snapshot
// - Fail-closed lifecycle transition evaluator (legal_hold & terminal absorption, MChD-003, Human Gate)

import frontier_doc/context_sha256
import frontier_doc/registry_types.{
  type BroadcastedChildSummary, type DocumentRecord, type LifecycleStatus, type ParentContext,
  type RegistryError, type TransitionCommand, type TransitionVerdict, Allowed, Broadcasted,
  BroadcastedChildSummary, Cancelled, ContextSha256Mismatch, Denied, Draft, DryRunPrecheck,
  HumanVerified, InvalidTransition, LegalHold, LegalHoldImmutable, LiveDispatch, Mchd003Required,
  NonBroadcastedChildInContext, ParentLegalHoldBlocked, SignatoryNotHuman, SignedKey, Superseded,
  TerminalStatusImmutable,
}
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string

pub fn build_parent_context(
  parent: DocumentRecord,
  all_children: List(DocumentRecord),
) -> Result(ParentContext, RegistryError) {
  let broadcasted_only =
    all_children
    |> list.filter(fn(child) { child.status == Broadcasted })
    |> list.map(fn(child) {
      BroadcastedChildSummary(
        doc_id: child.doc_id,
        amount: child.amount,
        valid_from: registry_types.window_valid_from(child.window),
        valid_to: registry_types.window_valid_to(child.window),
      )
    })
    |> list.sort(fn(a, b) {
      string.compare(registry_types.guid_value(a.doc_id), registry_types.guid_value(b.doc_id))
    })

  let raw_sum =
    list.fold(broadcasted_only, 0, fn(acc, child) { acc + registry_types.amount_value(child.amount) })

  case registry_types.safe_amount(raw_sum) {
    Error(err) -> Error(err)
    Ok(cum_amount) -> {
      let parent_is_hold = parent.status == LegalHold
      let fp_str = case parent.mchd_003_fp {
        Some(fp) -> registry_types.mchd_fingerprint_value(fp)
        None -> ""
      }
      let canonical =
        canonical_context_string(
          registry_types.guid_value(parent.doc_id),
          registry_types.status_code(parent.status),
          registry_types.amount_value(parent.amount),
          parent_is_hold,
          fp_str,
          broadcasted_only,
          registry_types.amount_value(cum_amount),
        )
      let digest = context_sha256.sha256_utf8_hex(canonical)
      Ok(
        registry_types.make_parent_context_internal(
          parent.doc_id,
          parent.status,
          parent.amount,
          parent_is_hold,
          parent.mchd_003_fp,
          broadcasted_only,
          cum_amount,
          digest,
        ),
      )
    }
  }
}

pub fn validate_context_children_strict(
  claimed_children: List(DocumentRecord),
) -> Result(Nil, List(RegistryError)) {
  let bad =
    claimed_children
    |> list.filter(fn(c) { c.status != Broadcasted })
    |> list.map(fn(c) {
      NonBroadcastedChildInContext(doc_id: registry_types.guid_value(c.doc_id), status: c.status)
    })
  case bad {
    [] -> Ok(Nil)
    errs -> Error(errs)
  }
}

pub fn canonical_context_string(
  parent_doc_id: String,
  parent_status: String,
  parent_amount: Int,
  parent_legal_hold: Bool,
  active_mchd_003_fp: String,
  children: List(BroadcastedChildSummary),
  cumulative_children_amount: Int,
) -> String {
  let lh_str = case parent_legal_hold {
    True -> "true"
    False -> "false"
  }
  let child_parts =
    children
    |> list.map(fn(c) {
      registry_types.guid_value(c.doc_id)
      <> ":"
      <> int.to_string(registry_types.amount_value(c.amount))
      <> ":"
      <> int.to_string(c.valid_from)
      <> ":"
      <> int.to_string(c.valid_to)
    })
    |> string.join(",")

  "s01_parent_ctx_v1|"
  <> parent_doc_id
  <> "|"
  <> parent_status
  <> "|"
  <> int.to_string(parent_amount)
  <> "|"
  <> lh_str
  <> "|"
  <> active_mchd_003_fp
  <> "|"
  <> int.to_string(cumulative_children_amount)
  <> "|"
  <> child_parts
}

pub fn evaluate_transition(
  record: DocumentRecord,
  parent_ctx: ParentContext,
  cmd: TransitionCommand,
) -> TransitionVerdict {
  let actual_sha = registry_types.parent_context_sha256(parent_ctx)
  let sha_errors = case string.lowercase(cmd.expected_context_sha256) == actual_sha {
    True -> []
    False -> [ContextSha256Mismatch(expected: cmd.expected_context_sha256, actual: actual_sha)]
  }

  let state_errors = case record.status == cmd.from_status {
    True -> []
    False -> [InvalidTransition(from: record.status, to: cmd.to_status)]
  }

  let transition_errors = check_matrix(record.status, cmd, parent_ctx)
  let all_errors = list.flatten([sha_errors, state_errors, transition_errors])

  case all_errors {
    [] -> {
      let requires_wal = case cmd.execution_plane {
        DryRunPrecheck -> False
        LiveDispatch -> True
      }
      Allowed(next_status: cmd.to_status, context_sha256: actual_sha, requires_wal_commit: requires_wal)
    }
    errs -> Denied(reasons: errs)
  }
}

fn check_matrix(
  current: LifecycleStatus,
  cmd: TransitionCommand,
  parent_ctx: ParentContext,
) -> List(RegistryError) {
  case current, cmd.to_status {
    LegalHold, _ -> [LegalHoldImmutable]
    Cancelled, _ -> [TerminalStatusImmutable(status: Cancelled)]
    Superseded, _ -> [TerminalStatusImmutable(status: Superseded)]

    Draft, Broadcasted -> {
      let e1 = case cmd.actor_trust_level {
        HumanVerified -> []
        _ -> [SignatoryNotHuman]
      }
      let e2 = case cmd.mchd_003_fp {
        Some(_) -> []
        None -> [Mchd003Required]
      }
      let e3 = case registry_types.parent_context_legal_hold(parent_ctx) {
        True -> [ParentLegalHoldBlocked]
        False -> []
      }
      list.flatten([e1, e2, e3])
    }

    Draft, Cancelled ->
      case cmd.actor_trust_level {
        HumanVerified | SignedKey -> []
        _ -> [SignatoryNotHuman]
      }

    Draft, LegalHold ->
      case cmd.actor_trust_level {
        HumanVerified -> []
        _ -> [SignatoryNotHuman]
      }

    Broadcasted, Superseded -> {
      let e1 = case cmd.actor_trust_level {
        HumanVerified -> []
        _ -> [SignatoryNotHuman]
      }
      let e2 = case cmd.mchd_003_fp {
        Some(_) -> []
        None -> [Mchd003Required]
      }
      let e3 = case registry_types.parent_context_legal_hold(parent_ctx) {
        True -> [ParentLegalHoldBlocked]
        False -> []
      }
      list.flatten([e1, e2, e3])
    }

    Broadcasted, Cancelled ->
      case cmd.actor_trust_level {
        HumanVerified -> []
        _ -> [SignatoryNotHuman]
      }

    Broadcasted, LegalHold ->
      case cmd.actor_trust_level {
        HumanVerified -> []
        _ -> [SignatoryNotHuman]
      }

    from_s, to_s -> [InvalidTransition(from: from_s, to: to_s)]
  }
}
