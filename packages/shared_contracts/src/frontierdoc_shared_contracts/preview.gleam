//// Shared wire contracts for PreviewDiff (CMS-02) and Personal AI Assistant DLP metadata (152-FZ / pii_firewall).

import gleam/dynamic/decode
import gleam/json
import gleam/string

pub type PreviewDiff {
  PreviewDiff(
    preview_diff_token: String,
    preview_diff_sha256: String,
    reason: String,
  )
}

pub type AssistantReplyMeta {
  AssistantReplyMeta(pii_tokenized: Bool, redacted_count: Int)
}

pub fn is_valid_preview_diff(diff: PreviewDiff) -> Bool {
  !string.is_empty(diff.preview_diff_token)
  && !string.is_empty(diff.preview_diff_sha256)
}

pub fn encode_preview_diff(diff: PreviewDiff) -> String {
  json.object([
    #("preview_diff_token", json.string(diff.preview_diff_token)),
    #("preview_diff_sha256", json.string(diff.preview_diff_sha256)),
    #("reason", json.string(diff.reason)),
  ])
  |> json.to_string
}

pub fn decode_preview_diff(raw_json: String) -> Result(PreviewDiff, Nil) {
  let dec = {
    use tok <- decode.field("preview_diff_token", decode.string)
    use sha <- decode.field("preview_diff_sha256", decode.string)
    use rsn <- decode.field("reason", decode.string)
    decode.success(PreviewDiff(
      preview_diff_token: tok,
      preview_diff_sha256: sha,
      reason: rsn,
    ))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(v) -> Ok(v)
    Error(_) -> Error(Nil)
  }
}

pub fn encode_assistant_reply_meta(meta: AssistantReplyMeta) -> String {
  json.object([
    #("pii_tokenized", json.bool(meta.pii_tokenized)),
    #("redacted_count", json.int(meta.redacted_count)),
  ])
  |> json.to_string
}

pub fn decode_assistant_reply_meta(
  raw_json: String,
) -> Result(AssistantReplyMeta, Nil) {
  let dec = {
    use tok <- decode.field("pii_tokenized", decode.bool)
    use cnt <- decode.field("redacted_count", decode.int)
    decode.success(AssistantReplyMeta(pii_tokenized: tok, redacted_count: cnt))
  }
  case json.parse(from: raw_json, using: dec) {
    Ok(v) -> Ok(v)
    Error(_) -> Error(Nil)
  }
}
