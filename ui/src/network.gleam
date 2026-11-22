//// Сетевой статус браузера (offline / online) через JS-FFI.
//// Периферийный бейдж в шапке: без модалок и новых кнопок (Calm UI).

@external(javascript, "./network_ffi.mjs", "init")
pub fn init(on_offline: fn() -> Nil, on_online: fn() -> Nil) -> Nil
