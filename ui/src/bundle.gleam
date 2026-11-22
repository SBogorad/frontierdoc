//// Обмен подписанными капсулами .fdoc-bundle без ЦОДа (режим G-WAN).
//// Экспорт/импорт через тонкий JS-FFI: канонический JSON + SHA-256 через
//// crypto.subtle.digest, нативный navigator.share с откатом на скачивание.
//// При подмене 1 байта импорт возвращает BAD_BUNDLE_HASH (Fail-Closed).

@external(javascript, "./bundle_ffi.mjs", "export_bundle")
pub fn export_bundle(documents_json: String, on_done: fn(String) -> Nil) -> Nil

@external(javascript, "./bundle_ffi.mjs", "import_bundle")
pub fn import_bundle(on_done: fn(String) -> Nil) -> Nil
