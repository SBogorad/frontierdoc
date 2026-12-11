//// Standard JSON envelope codec for `{ok, error_code, message_ru}` (ADR-012).

import frontierdoc_shared_contracts/errors.{type ApiErrorCode}
import gleam/dynamic/decode
import gleam/json

pub fn encode_error_envelope(code: ApiErrorCode) -> String {
  json.object([
    #("ok", json.bool(False)),
    #("error_code", json.string(errors.to_wire_code(code))),
    #("http_status", json.int(errors.http_status(code))),
    #("message_ru", json.string(errors.error_message_ru(code))),
  ])
  |> json.to_string
}

pub fn decode_error_code(raw_json: String) -> Result(ApiErrorCode, Nil) {
  let code_decoder = {
    use ok <- decode.field("ok", decode.bool)
    use wire <- decode.field("error_code", decode.string)
    decode.success(#(ok, wire))
  }
  case json.parse(from: raw_json, using: code_decoder) {
    Ok(#(False, wire)) -> errors.from_wire_code(wire)
    _ -> Error(Nil)
  }
}
