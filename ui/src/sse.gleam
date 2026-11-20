//// Подписка на серверный поток событий (SSE) через JS-FFI.
////
//// Клиент получает кадр `edms_sync` и обновляет состояние без перезагрузки
//// страницы. Индикатор статуса намеренно периферийный (Calm UI): без модалок
//// и всплывающих окон — только точка ● Live / ○ Reconnecting.

import gleam/string

pub type Status {
  Live
  Reconnecting
  Disconnected
}

pub fn status_from_string(raw: String) -> Status {
  case raw {
    "live" -> Live
    "reconnecting" -> Reconnecting
    _ -> Disconnected
  }
}

pub fn status_label(status: Status) -> String {
  case status {
    Live -> "● Live SSE"
    Reconnecting -> "○ Reconnecting"
    Disconnected -> "○ Offline"
  }
}

@external(javascript, "./sse_ffi.mjs", "connect")
pub fn connect(
  url: String,
  on_message: fn(String) -> Nil,
  on_status: fn(String) -> Nil,
) -> Nil

@external(javascript, "./sse_ffi.mjs", "close")
pub fn close() -> Nil

/// Отключена ли подписка режимом ?nosse=1 (снимки DOM в тестах).
@external(javascript, "./sse_ffi.mjs", "disabled")
pub fn disabled() -> Bool

/// Сервер отдаёт поток кадрами.
///
/// `frames=0` — бесконечный поток (браузер держит соединение), но headless
/// Chromium с `--virtual-time-budget` на нём не завершает загрузку, поэтому
/// по умолчанию берём длинную, но конечную серию: браузер успевает отрисовать
/// страницу, а EventSource сам переподключается после закрытия потока.
pub fn stream_url(unlimited: Bool) -> String {
  case unlimited {
    True -> "/api/events/stream?frames=0"
    False -> "/api/events/stream?frames=120"
  }
}

/// Извлекает признак обновления из кадра SSE. Кадр — JSON строкой.
pub fn is_sync_frame(payload: String) -> Bool {
  string.contains(payload, "EDMS_SYNC_FRAME")
  || string.contains(payload, "edms_sync")
}

/// Параметр адресной строки (для автотестов экранов).
@external(javascript, "./sse_ffi.mjs", "query")
pub fn query(name: String) -> String
