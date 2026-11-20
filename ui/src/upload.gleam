//// Загрузка вложения из браузера (input[type=file] через JS-FFI).

@external(javascript, "./upload_ffi.mjs", "pick_and_upload")
pub fn pick_and_upload(doc_id: String, on_done: fn(String) -> Nil) -> Nil

/// Разбор ответа FFI: "ok:<att_id>:<sha256>" | "error:<...>" | "cancelled".
pub fn is_ok(result: String) -> Bool {
  case result {
    "ok:" <> _ -> True
    _ -> False
  }
}
