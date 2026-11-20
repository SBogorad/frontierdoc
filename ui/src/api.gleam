//// Доступ к REST API Elixir-сервера FrontierDoc.
////
//// Клиент не содержит бизнес-правил: он только читает состояние и отправляет
//// команды. Все инварианты проверяются ядром Gleam на сервере.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/result
import gleam/string
import lustre/effect.{type Effect}
import rsvp

pub type Document {
  Document(
    id: String,
    title: String,
    status: String,
    amount: Int,
    quorum_met: Bool,
    addressees: Int,
    signer: String,
    home_unit: String,
  )
}

pub type State {
  State(
    documents: List(Document),
    roles: List(#(String, String)),
    chain_verified: Int,
    storage_adapter: String,
  )
}

pub type ApiError {
  NetworkError
  DecodeError(String)
  Rejected(Int, String)
}

/// Человекочитаемая категория статуса для UI.
pub fn status_label(status: String) -> String {
  case status {
    "broadcasted" -> "Разослан"
    "quarantined" -> "В карантине"
    "quorum_reached" -> "Кворум достигнут"
    "revoked" -> "Отозван"
    "disputed" -> "Спор"
    "suspended_by_parent" -> "Приостановлен"
    _ -> status
  }
}

/// Статус требует решения человека?
pub fn needs_action(status: String) -> Bool {
  status == "broadcasted" || status == "disputed"
}

// ─── Декодеры ────────────────────────────────────────────────────────────────

pub fn decode_document() -> decode.Decoder(Document) {
  use id <- decode.field("doc_id", decode.string)
  use title <- decode.field("title", decode.string)
  use status <- decode.field("status", decode.string)
  use amount <- decode.field("amount_sesterces", decode.int)
  use quorum <- decode.field("quorum_met", decode.bool)
  use deliveries <- decode.field(
    "deliveries",
    decode.dict(decode.string, decode.success(Nil)),
  )
  use signer <- decode.field(
    "mandate",
    decode.at(["signer_name"], decode.string),
  )
  use home_unit <- decode.field(
    "mandate",
    decode.at(["home_unit"], decode.string),
  )

  decode.success(Document(
    id: id,
    title: title,
    status: status,
    amount: amount,
    quorum_met: quorum,
    addressees: dict.size(deliveries),
    signer: signer,
    home_unit: home_unit,
  ))
}

pub fn decode_state() -> decode.Decoder(State) {
  use documents <- decode.field("documents", decode.list(decode_document()))
  // roles приходит словарём: ключ роли -> объект с полем title.
  use roles <- decode.field(
    "roles",
    decode.dict(decode.string, decode.at(["title"], decode.string)),
  )
  use chain <- decode.field(
    "audit_chain",
    decode.at(["verified_entries"], decode.int),
  )
  use adapter <- decode.field("storage_adapter", decode.string)

  decode.success(State(
    documents: documents,
    roles: dict.to_list(roles),
    chain_verified: chain,
    storage_adapter: adapter,
  ))
}

// ─── Запросы ─────────────────────────────────────────────────────────────────

pub fn load_state(
  on_result: fn(Result(State, ApiError)) -> msg,
) -> Effect(msg) {
  rsvp.get(
    "/api/state",
    rsvp.expect_json(decode_state(), fn(result) { on_result(map_error(result)) }),
  )
}

pub fn acknowledge(
  doc_id: String,
  role_id: String,
  decision: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([
      #("doc_id", json.string(doc_id)),
      #("role_id", json.string(role_id)),
      #("status", json.string(decision)),
    ])

  rsvp.post(
    "/api/acknowledge",
    body,
    rsvp.expect_json(decode.dict(decode.string, decode.string), fn(result) {
      on_result(case result {
        Ok(fields) -> Ok(dict.get(fields, "result") |> result.unwrap("ok"))
        Error(rsvp.JsonError(_)) ->
          Error(DecodeError("Ответ сервера не разобран"))
        Error(_) -> Error(Rejected(0, "Сервер отклонил действие"))
      })
    }),
  )
}

fn map_error(result: Result(a, rsvp.Error(String))) -> Result(a, ApiError) {
  case result {
    Ok(v) -> Ok(v)
    Error(rsvp.JsonError(_)) -> Error(DecodeError("Ответ сервера не разобран"))
    Error(rsvp.UnhandledResponse(_)) ->
      Error(Rejected(0, "Неожиданный ответ сервера"))
    Error(_) -> Error(NetworkError)
  }
}

// ─── Совещания (M1–M4) ───────────────────────────────────────────────────────

pub type Participant {
  Participant(name: String, role: String, status: String)
}

pub type Meeting {
  Meeting(
    id: String,
    status: String,
    violations: List(String),
    participants: List(Participant),
  )
}

fn decode_participant() -> decode.Decoder(Participant) {
  use name <- decode.field("name", decode.string)
  use role <- decode.field("role", decode.string)
  use status <- decode.field("status", decode.string)
  decode.success(Participant(name: name, role: role, status: status))
}

pub fn decode_meeting() -> decode.Decoder(Meeting) {
  use id <- decode.field("meeting_id", decode.string)
  use status <- decode.field("status", decode.string)
  use violations <- decode.field("violations", decode.list(decode.string))
  use participants <- decode.field(
    "participants",
    decode.list(decode_participant()),
  )
  decode.success(Meeting(
    id: id,
    status: status,
    violations: violations,
    participants: participants,
  ))
}

pub fn load_meeting(
  on_result: fn(Result(Meeting, ApiError)) -> msg,
) -> Effect(msg) {
  rsvp.get(
    "/api/meetings?confirmed=5&required=4",
    rsvp.expect_json(decode_meeting(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

// ─── Отпуска (V1–V3) ─────────────────────────────────────────────────────────

pub type VacationRequest {
  VacationRequest(
    employee: String,
    period: String,
    days: Int,
    status: String,
    deputy: String,
  )
}

pub type Vacations {
  Vacations(
    status: String,
    violations: List(String),
    requests: List(VacationRequest),
  )
}

fn decode_vacation_request() -> decode.Decoder(VacationRequest) {
  use employee <- decode.field("employee", decode.string)
  use period <- decode.field("period", decode.string)
  use days <- decode.field("days", decode.int)
  use status <- decode.field("status", decode.string)
  use deputy <- decode.field("deputy", decode.string)
  decode.success(VacationRequest(
    employee: employee,
    period: period,
    days: days,
    status: status,
    deputy: deputy,
  ))
}

pub fn decode_vacations() -> decode.Decoder(Vacations) {
  use status <- decode.field("status", decode.string)
  use violations <- decode.field("violations", decode.list(decode.string))
  use requests <- decode.field(
    "requests",
    decode.list(decode_vacation_request()),
  )
  decode.success(Vacations(
    status: status,
    violations: violations,
    requests: requests,
  ))
}

pub fn load_vacations(
  on_result: fn(Result(Vacations, ApiError)) -> msg,
) -> Effect(msg) {
  rsvp.get(
    "/api/vacations",
    rsvp.expect_json(decode_vacations(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

// ─── Создание документа (Задача 52.1) ───────────────────────────────────────

/// Результат прохождения турникета 32 фронтиров.
pub type DispatchResult {
  DispatchResult(
    allowed: Bool,
    doc_id: String,
    reason_codes: List(String),
    hint: String,
  )
}

pub fn decode_dispatch() -> decode.Decoder(DispatchResult) {
  use allowed <- decode.field("allowed", decode.bool)
  use doc_id <- decode.field("doc_id", decode.string)
  use codes <- decode.field("reason_codes", decode.list(decode.string))
  use hint <- decode.field("hint", decode.string)

  decode.success(DispatchResult(
    allowed: allowed,
    doc_id: doc_id,
    reason_codes: codes,
    hint: hint,
  ))
}

/// Отправляет новый документ. Сервер прогоняет его через все фронтиры и
/// возвращает вердикт: ALLOW либо список reason_codes для исправления.
pub fn create_document(
  title: String,
  home_unit: String,
  amount: Int,
  body_text: String,
  actor_kind: String,
  on_result: fn(Result(DispatchResult, ApiError)) -> msg,
) -> Effect(msg) {
  let body_json =
    json.object([
      #("title", json.string(title)),
      #("home_unit", json.string(home_unit)),
      #("amount_sesterces", json.int(amount)),
      #("body_text", json.string(body_text)),
      #("actor_kind", json.string(actor_kind)),
    ])

  rsvp.post(
    "/api/dispatch",
    body_json,
    rsvp.expect_json(decode_dispatch(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

// ─── Подача заявки на отпуск (Задача 52.2) ──────────────────────────────────

pub type VacationDecision {
  VacationDecision(allowed: Bool, reason_codes: List(String))
}

pub fn decode_vacation_decision() -> decode.Decoder(VacationDecision) {
  use allowed <- decode.field("allowed", decode.bool)
  use codes <- decode.field("reason_codes", decode.list(decode.string))

  decode.success(VacationDecision(allowed: allowed, reason_codes: codes))
}

pub fn request_vacation(
  employee: String,
  start_day: Int,
  end_day: Int,
  deputy: String,
  on_result: fn(Result(VacationDecision, ApiError)) -> msg,
) -> Effect(msg) {
  let body_json =
    json.object([
      #("employee", json.string(employee)),
      #("start_day", json.int(start_day)),
      #("end_day", json.int(end_day)),
      #("deputy", json.string(deputy)),
    ])

  rsvp.post(
    "/api/vacations",
    body_json,
    rsvp.expect_json(decode_vacation_decision(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

// ─── Вложения (Задача 52.1.3) ────────────────────────────────────────────────

pub type Attachment {
  Attachment(att_id: String, filename: String, size: Int, sha256: String)
}

fn decode_attachment() -> decode.Decoder(Attachment) {
  use att_id <- decode.field("att_id", decode.string)
  use filename <- decode.field("filename", decode.string)
  use size <- decode.field("size", decode.int)
  use sha <- decode.field("sha256", decode.string)

  decode.success(Attachment(
    att_id: att_id,
    filename: filename,
    size: size,
    sha256: sha,
  ))
}

pub fn decode_attachments() -> decode.Decoder(List(Attachment)) {
  use items <- decode.field("attachments", decode.list(decode_attachment()))
  decode.success(items)
}

pub fn load_attachments(
  doc_id: String,
  on_result: fn(Result(List(Attachment), ApiError)) -> msg,
) -> Effect(msg) {
  rsvp.get(
    "/api/documents/" <> doc_id <> "/attachments",
    rsvp.expect_json(decode_attachments(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

/// Короткий вид SHA-256 для карточки: первые 12 символов.
pub fn short_sha(sha: String) -> String {
  case string.length(sha) > 12 {
    True -> string.slice(sha, 0, 12) <> "…"
    False -> sha
  }
}

// ─── Сброс демо-стенда (Задача 52.3) ────────────────────────────────────────

pub fn reset_demo(
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  rsvp.post(
    "/api/demo/reset",
    json.object([]),
    rsvp.expect_json(decode.dict(decode.string, decode.string), fn(result) {
      on_result(case result {
        Ok(_) -> Ok("сброшено")
        Error(_) -> Error(Rejected(0, "сброс не выполнен"))
      })
    }),
  )
}
