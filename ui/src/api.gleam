//// Доступ к REST API Elixir-сервера FrontierDoc.
////
//// Клиент не содержит бизнес-правил: он только читает состояние и отправляет
//// команды. Все инварианты проверяются ядром Gleam на сервере.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/result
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

fn decode_document() -> decode.Decoder(Document) {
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

fn decode_state() -> decode.Decoder(State) {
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

  decode.success(State(
    documents: documents,
    roles: dict.to_list(roles),
    chain_verified: chain,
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

fn decode_meeting() -> decode.Decoder(Meeting) {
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

fn decode_vacations() -> decode.Decoder(Vacations) {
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
