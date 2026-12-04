// Layer II S-01 DocumentRegistry typed ADTs and opaque value invariants (BEAM + JS).
// Zero edits to frozen Layer I (src/). Clean-Room MIT, Zero-PII.

import gleam/list
import gleam/option.{type Option}
import gleam/string

pub const max_safe_amount = 9007199254740991

pub type DocumentKind {
  Order
  Letter
  Normative
}

pub type LifecycleStatus {
  Draft
  Broadcasted
  Cancelled
  Superseded
  LegalHold
}

pub type ActorTrust {
  HumanVerified
  SignedKey
  BrowserUnsigned
}

pub type ExecutionPlane {
  DryRunPrecheck
  LiveDispatch
}

pub type RegistryError {
  SignatoryNotHuman
  InvalidTransition(from: LifecycleStatus, to: LifecycleStatus)
  LegalHoldImmutable
  TerminalStatusImmutable(status: LifecycleStatus)
  Mchd003Required
  InvalidAmountNegativeOrNan(raw_value: Int)
  InvalidBitemporalWindow(valid_from: Int, valid_to: Int)
  PiiRawDataForbidden
  NonBroadcastedChildInContext(doc_id: String, status: LifecycleStatus)
  ContextSha256Mismatch(expected: String, actual: String)
  ParentLegalHoldBlocked
  InvalidGuid(raw: String)
  InvalidPiiToken(raw: String)
}

pub type TransitionVerdict {
  Allowed(next_status: LifecycleStatus, context_sha256: String, requires_wal_commit: Bool)
  Denied(reasons: List(RegistryError))
}

pub opaque type SafeAmount {
  SafeAmount(value: Int)
}

pub opaque type Guid {
  Guid(value: String)
}

pub opaque type PiiToken {
  PiiToken(value: String)
}

pub opaque type MchdFingerprint {
  MchdFingerprint(value: String)
}

pub opaque type BitemporalWindow {
  BitemporalWindow(valid_from: Int, valid_to: Int, recorded_at: Int)
}

pub type DocumentRecord {
  DocumentRecord(
    doc_id: Guid,
    document_kind: DocumentKind,
    status: LifecycleStatus,
    parent_doc_id: Option(Guid),
    amount: SafeAmount,
    window: BitemporalWindow,
    mchd_003_fp: Option(MchdFingerprint),
    pii_token: PiiToken,
  )
}

pub type BroadcastedChildSummary {
  BroadcastedChildSummary(
    doc_id: Guid,
    amount: SafeAmount,
    valid_from: Int,
    valid_to: Int,
  )
}

pub opaque type ParentContext {
  ParentContext(
    parent_doc_id: Guid,
    parent_status: LifecycleStatus,
    parent_amount: SafeAmount,
    parent_legal_hold: Bool,
    active_mchd_003_fp: Option(MchdFingerprint),
    broadcasted_children: List(BroadcastedChildSummary),
    cumulative_children_amount: SafeAmount,
    context_sha256: String,
  )
}

pub type TransitionCommand {
  TransitionCommand(
    command_id: String,
    doc_id: Guid,
    from_status: LifecycleStatus,
    to_status: LifecycleStatus,
    actor_id: String,
    actor_trust_level: ActorTrust,
    mchd_003_fp: Option(MchdFingerprint),
    expected_context_sha256: String,
    execution_plane: ExecutionPlane,
  )
}

pub fn safe_amount(raw: Int) -> Result(SafeAmount, RegistryError) {
  case raw >= 0 && raw <= max_safe_amount {
    True -> Ok(SafeAmount(value: raw))
    False -> Error(InvalidAmountNegativeOrNan(raw_value: raw))
  }
}

pub fn amount_value(a: SafeAmount) -> Int {
  a.value
}

pub fn guid(raw: String) -> Result(Guid, RegistryError) {
  let lower = string.lowercase(string.trim(raw))
  let parts = string.split(lower, "-")
  case parts {
    [p1, p2, p3, p4, p5] ->
      case
        string.length(p1) == 8
        && string.length(p2) == 4
        && string.length(p3) == 4
        && string.length(p4) == 4
        && string.length(p5) == 12
        && is_hex_string(p1 <> p2 <> p3 <> p4 <> p5)
      {
        True -> Ok(Guid(value: lower))
        False -> Error(InvalidGuid(raw: raw))
      }
    _ -> Error(InvalidGuid(raw: raw))
  }
}

pub fn guid_value(g: Guid) -> String {
  g.value
}

pub fn pii_token(raw: String) -> Result(PiiToken, RegistryError) {
  let trimmed = string.trim(raw)
  case string.starts_with(trimmed, "pii_tok_") {
    False -> Error(PiiRawDataForbidden)
    True -> {
      let suffix = string.drop_start(trimmed, 8)
      let len = string.length(suffix)
      case len >= 16 && len <= 64 && is_hex_string(suffix) {
        True -> Ok(PiiToken(value: trimmed))
        False -> Error(InvalidPiiToken(raw: raw))
      }
    }
  }
}

pub fn pii_token_value(t: PiiToken) -> String {
  t.value
}

pub fn mchd_fingerprint(raw: String) -> Result(MchdFingerprint, RegistryError) {
  let lower = string.lowercase(string.trim(raw))
  case string.length(lower) == 64 && is_hex_string(lower) {
    True -> Ok(MchdFingerprint(value: lower))
    False -> Error(Mchd003Required)
  }
}

pub fn mchd_fingerprint_value(fp: MchdFingerprint) -> String {
  fp.value
}

pub fn bitemporal_window(
  valid_from: Int,
  valid_to: Int,
  recorded_at: Int,
) -> Result(BitemporalWindow, RegistryError) {
  case valid_from < valid_to && recorded_at > 0 {
    True -> Ok(BitemporalWindow(valid_from: valid_from, valid_to: valid_to, recorded_at: recorded_at))
    False -> Error(InvalidBitemporalWindow(valid_from: valid_from, valid_to: valid_to))
  }
}

pub fn window_valid_from(w: BitemporalWindow) -> Int {
  w.valid_from
}

pub fn window_valid_to(w: BitemporalWindow) -> Int {
  w.valid_to
}

pub fn window_recorded_at(w: BitemporalWindow) -> Int {
  w.recorded_at
}

pub fn make_parent_context_internal(
  parent_doc_id: Guid,
  parent_status: LifecycleStatus,
  parent_amount: SafeAmount,
  parent_legal_hold: Bool,
  active_mchd_003_fp: Option(MchdFingerprint),
  broadcasted_children: List(BroadcastedChildSummary),
  cumulative_children_amount: SafeAmount,
  context_sha256: String,
) -> ParentContext {
  ParentContext(
    parent_doc_id: parent_doc_id,
    parent_status: parent_status,
    parent_amount: parent_amount,
    parent_legal_hold: parent_legal_hold,
    active_mchd_003_fp: active_mchd_003_fp,
    broadcasted_children: broadcasted_children,
    cumulative_children_amount: cumulative_children_amount,
    context_sha256: context_sha256,
  )
}

pub fn parent_context_sha256(ctx: ParentContext) -> String {
  ctx.context_sha256
}

pub fn parent_context_legal_hold(ctx: ParentContext) -> Bool {
  ctx.parent_legal_hold
}

pub fn parent_context_children(ctx: ParentContext) -> List(BroadcastedChildSummary) {
  ctx.broadcasted_children
}

pub fn parent_context_cumulative_amount(ctx: ParentContext) -> SafeAmount {
  ctx.cumulative_children_amount
}

pub fn status_code(status: LifecycleStatus) -> String {
  case status {
    Draft -> "draft"
    Broadcasted -> "broadcasted"
    Cancelled -> "cancelled"
    Superseded -> "superseded"
    LegalHold -> "legal_hold"
  }
}

pub fn kind_code(kind: DocumentKind) -> String {
  case kind {
    Order -> "ORDER"
    Letter -> "LETTER"
    Normative -> "NORMATIVE"
  }
}

pub fn error_code(err: RegistryError) -> String {
  case err {
    SignatoryNotHuman -> "SIGNATORY_NOT_HUMAN"
    InvalidTransition(_, _) -> "INVALID_TRANSITION"
    LegalHoldImmutable -> "LEGAL_HOLD_IMMUTABLE"
    TerminalStatusImmutable(_) -> "TERMINAL_STATUS_IMMUTABLE"
    Mchd003Required -> "MCHD_003_REQUIRED"
    InvalidAmountNegativeOrNan(_) -> "INVALID_AMOUNT_NEGATIVE_OR_NAN"
    InvalidBitemporalWindow(_, _) -> "INVALID_BITEMPORAL_WINDOW"
    PiiRawDataForbidden -> "PII_RAW_DATA_FORBIDDEN"
    NonBroadcastedChildInContext(_, _) -> "NON_BROADCASTED_CHILD_IN_CONTEXT"
    ContextSha256Mismatch(_, _) -> "CONTEXT_SHA256_MISMATCH"
    ParentLegalHoldBlocked -> "PARENT_LEGAL_HOLD_BLOCKED"
    InvalidGuid(_) -> "INVALID_GUID"
    InvalidPiiToken(_) -> "INVALID_PII_TOKEN"
  }
}

fn is_hex_string(s: String) -> Bool {
  case string.is_empty(s) {
    True -> False
    False ->
      s
      |> string.to_graphemes
      |> list.all(is_hex_char)
  }
}

fn is_hex_char(c: String) -> Bool {
  case c {
    "0" | "1" | "2" | "3" | "4" | "5" | "6" | "7" | "8" | "9" | "a" | "b" | "c" | "d" | "e" | "f" ->
      True
    _ -> False
  }
}
