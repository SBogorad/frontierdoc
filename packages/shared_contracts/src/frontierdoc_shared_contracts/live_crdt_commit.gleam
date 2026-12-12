//// Wave 2.3 Live CRDT -> Merkle WAL Isolation & S-16 Human Override Contract.
//// Aegis Directive 2026-12-11-dev-v0.1.0-aegis-directive-wave2-3-kickoff-archimedes-and-laplace Section 2.1.
//// Guarantees:
//// - Ephemeral live typing / CRDT ops produce strictly +0 Merkle WAL entries.
//// - Explicit commit produces strictly +1 Merkle WAL entry after mandatory RFC 8785 (JCS) canonicalization.
//// - S-16 collision resolution unconditionally prioritizes human manual overrides while keeping both
////   conflicting states available for diff-merge on subsequent automatic imports.

import frontierdoc_shared_contracts/canonical_jcs.{
  type JcsError, type JcsValue, CrdtMerkleCommitEnvelope,
  canonicalize_crdt_commit,
}
import frontierdoc_shared_contracts/external_agent.{
  type ActorType, is_valid_hex64,
}
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type LiveEditOp {
  InsertBlock(block_id: String, text: String)
  UpdateBlock(block_id: String, text: String)
  DeleteBlockDraft(block_id: String)
}

pub type S16ConflictResolution {
  S16ConflictResolution(
    field_key: String,
    active_value: String,
    human_override_value: String,
    auto_import_value: String,
    human_override_revision: Int,
    human_override_preserved: Bool,
    diff_merge_available: Bool,
  )
}

pub type LiveSessionState {
  LiveSessionState(
    doc_id: String,
    base_revision_sha256: String,
    pending_ops_count: Int,
    wal_entries_count: Int,
    last_wal_canonical_jcs: Option(String),
    s16_overrides: List(S16ConflictResolution),
  )
}

pub type LiveCommitReceipt {
  LiveCommitReceipt(
    doc_id: String,
    base_revision_sha256: String,
    crdt_state_digest_sha256: String,
    canonical_jcs_payload: String,
    wal_entries_before: Int,
    wal_entries_after: Int,
    wal_delta: Int,
    committed_ops_count: Int,
  )
}

pub type LiveCrdtError {
  EmptyDocId
  InvalidBaseRevision
  NegativeWalCount
  NoPendingOpsToCommit
  EmptyFieldKey
  NonPositiveRevision
  JcsCanonicalizationFailed(JcsError)
}

/// Initializes an isolated live editing session anchored to a verified base revision.
pub fn init_live_session(
  doc_id: String,
  base_revision_sha256: String,
  initial_wal_entries: Int,
) -> Result(LiveSessionState, LiveCrdtError) {
  case string.is_empty(string.trim(doc_id)) {
    True -> Error(EmptyDocId)
    False ->
      case !is_valid_hex64(base_revision_sha256) {
        True -> Error(InvalidBaseRevision)
        False ->
          case initial_wal_entries < 0 {
            True -> Error(NegativeWalCount)
            False ->
              Ok(LiveSessionState(
                doc_id: doc_id,
                base_revision_sha256: string.lowercase(base_revision_sha256),
                pending_ops_count: 0,
                wal_entries_count: initial_wal_entries,
                last_wal_canonical_jcs: None,
                s16_overrides: [],
              ))
          }
      }
  }
}

/// Applies a single ephemeral live CRDT operation.
/// Invariant: wal_entries_count changes by strictly +0.
pub fn apply_live_crdt_op(
  state: LiveSessionState,
  _op: LiveEditOp,
) -> LiveSessionState {
  LiveSessionState(
    ..state,
    pending_ops_count: state.pending_ops_count + 1,
    wal_entries_count: state.wal_entries_count,
  )
}

/// Applies a stream of ephemeral live CRDT operations with strictly +0 WAL growth.
pub fn apply_live_crdt_ops(
  state: LiveSessionState,
  ops: List(LiveEditOp),
) -> LiveSessionState {
  list.fold(ops, state, apply_live_crdt_op)
}

/// Commits buffered live CRDT edits into Merkle WAL.
/// Enforces mandatory RFC 8785 canonicalization via canonical_jcs.gleam and strictly +1 WAL entry.
pub fn commit_live_session(
  state: LiveSessionState,
  crdt_state_digest_sha256: String,
  payload: JcsValue,
  actor_type: ActorType,
  delegated_by: String,
) -> Result(#(LiveSessionState, LiveCommitReceipt), LiveCrdtError) {
  case state.pending_ops_count <= 0 {
    True -> Error(NoPendingOpsToCommit)
    False -> {
      let envelope =
        CrdtMerkleCommitEnvelope(
          doc_id: state.doc_id,
          base_revision_sha256: state.base_revision_sha256,
          crdt_state_digest_sha256: crdt_state_digest_sha256,
          payload: payload,
          actor_type: actor_type,
          delegated_by: delegated_by,
        )
      case canonicalize_crdt_commit(envelope) {
        Error(jcs_err) -> Error(JcsCanonicalizationFailed(jcs_err))
        Ok(canonical_jcs) -> {
          let wal_after = state.wal_entries_count + 1
          let receipt =
            LiveCommitReceipt(
              doc_id: state.doc_id,
              base_revision_sha256: state.base_revision_sha256,
              crdt_state_digest_sha256: string.lowercase(
                crdt_state_digest_sha256,
              ),
              canonical_jcs_payload: canonical_jcs,
              wal_entries_before: state.wal_entries_count,
              wal_entries_after: wal_after,
              wal_delta: 1,
              committed_ops_count: state.pending_ops_count,
            )
          let next_state =
            LiveSessionState(
              ..state,
              pending_ops_count: 0,
              wal_entries_count: wal_after,
              last_wal_canonical_jcs: Some(canonical_jcs),
            )
          Ok(#(next_state, receipt))
        }
      }
    }
  }
}

/// Deterministic S-16 collision resolution matrix.
/// Unconditionally prioritizes human manual edits while retaining both states for diff-merge.
pub fn resolve_s16_collision(
  field_key: String,
  human_value: String,
  auto_import_value: String,
  human_override_revision: Int,
) -> Result(S16ConflictResolution, LiveCrdtError) {
  case string.is_empty(string.trim(field_key)) {
    True -> Error(EmptyFieldKey)
    False ->
      case human_override_revision <= 0 {
        True -> Error(NonPositiveRevision)
        False ->
          Ok(S16ConflictResolution(
            field_key: field_key,
            active_value: human_value,
            human_override_value: human_value,
            auto_import_value: auto_import_value,
            human_override_revision: human_override_revision,
            human_override_preserved: True,
            diff_merge_available: True,
          ))
      }
  }
}

/// Records an S-16 human override resolution in session history without mutating Merkle WAL count (+0).
pub fn record_s16_manual_override(
  state: LiveSessionState,
  resolution: S16ConflictResolution,
) -> LiveSessionState {
  LiveSessionState(
    ..state,
    s16_overrides: [resolution, ..state.s16_overrides],
    wal_entries_count: state.wal_entries_count,
  )
}
