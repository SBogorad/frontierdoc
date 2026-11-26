//// Доступ к REST API Elixir-сервера FrontierDoc.
////
//// Клиент не содержит бизнес-правил: он только читает состояние и отправляет
//// команды. Все инварианты проверяются ядром Gleam на сервере.

import gleam/dict.{type Dict}
import gleam/dynamic/decode
import gleam/json
import gleam/list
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

pub type AuditEvent {
  AuditEvent(
    seq: Int,
    event: String,
    doc_id: String,
    actor: String,
    ts_ms: Int,
    hash_short: String,
  )
}

pub type State {
  State(
    documents: List(Document),
    roles: List(#(String, String)),
    chain_verified: Int,
    storage_adapter: String,
    audit_events: List(AuditEvent),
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

pub fn decode_audit_event() -> decode.Decoder(AuditEvent) {
  use seq <- decode.field("seq", decode.int)
  use event <- decode.field("event", decode.string)
  use doc_id <- decode.field("doc_id", decode.string)
  use actor <- decode.field("actor", decode.string)
  use ts_ms <- decode.field("ts_ms", decode.int)
  use hash_short <- decode.field("hash_short", decode.string)

  decode.success(AuditEvent(
    seq: seq,
    event: event,
    doc_id: doc_id,
    actor: actor,
    ts_ms: ts_ms,
    hash_short: hash_short,
  ))
}

pub fn decode_audit_events() -> decode.Decoder(List(AuditEvent)) {
  use events <- decode.field("audit_events", decode.list(decode_audit_event()))
  decode.success(events)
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
  use audit_events <- decode.optional_field(
    "audit_events",
    [],
    decode.list(decode_audit_event()),
  )

  decode.success(State(
    documents: documents,
    roles: dict.to_list(roles),
    chain_verified: chain,
    storage_adapter: adapter,
    audit_events: audit_events,
  ))
}

// ─── Кодирование снимка для капсулы .fdoc-bundle ────────────────────────────

fn encode_document(doc: Document) -> json.Json {
  json.object([
    #("doc_id", json.string(doc.id)),
    #("title", json.string(doc.title)),
    #("status", json.string(doc.status)),
    #("amount_sesterces", json.int(doc.amount)),
    #("quorum_met", json.bool(doc.quorum_met)),
    #("deliveries", json.object([])),
    #(
      "mandate",
      json.object([
        #("signer_name", json.string(doc.signer)),
        #("home_unit", json.string(doc.home_unit)),
      ]),
    ),
  ])
}

fn encode_audit(event: AuditEvent) -> json.Json {
  json.object([
    #("seq", json.int(event.seq)),
    #("event", json.string(event.event)),
    #("doc_id", json.string(event.doc_id)),
    #("actor", json.string(event.actor)),
    #("ts_ms", json.int(event.ts_ms)),
    #("hash_short", json.string(event.hash_short)),
  ])
}

/// Снимок в формате ответа /api/state — капсула импортируется тем же декодером.
pub fn encode_state(state: State) -> String {
  json.to_string(
    json.object([
      #("documents", json.array(from: state.documents, of: encode_document)),
      #(
        "roles",
        json.object(
          list.map(state.roles, fn(role) {
            let #(id, title) = role
            #(id, json.object([#("title", json.string(title))]))
          }),
        ),
      ),
      #(
        "audit_chain",
        json.object([#("verified_entries", json.int(state.chain_verified))]),
      ),
      #("storage_adapter", json.string(state.storage_adapter)),
      #("audit_events", json.array(from: state.audit_events, of: encode_audit)),
    ]),
  )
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

/// M6 «Нулевое совещание»: обезличенный предподписной расчёт.
pub type MeetingPreflight {
  MeetingPreflight(
    call_needed: Bool,
    reason_codes: List(String),
    cost_rub: Int,
    burn_rate_per_min_rub: Int,
    duration_minutes: Int,
    participant_grades: List(String),
    overtime: Bool,
  )
}

pub fn decode_meeting_preflight() -> decode.Decoder(MeetingPreflight) {
  use call_needed <- decode.field("call_needed", decode.bool)
  use reason_codes <- decode.field("reason_codes", decode.list(decode.string))
  use cost_rub <- decode.field("cost_rub", decode.int)
  use burn_rate <- decode.field("burn_rate_per_min_rub", decode.int)
  use duration_minutes <- decode.field("duration_minutes", decode.int)
  use participant_grades <- decode.field(
    "participant_grades",
    decode.list(decode.string),
  )
  use overtime <- decode.field("overtime", decode.bool)
  decode.success(MeetingPreflight(
    call_needed: call_needed,
    reason_codes: reason_codes,
    cost_rub: cost_rub,
    burn_rate_per_min_rub: burn_rate,
    duration_minutes: duration_minutes,
    participant_grades: participant_grades,
    overtime: overtime,
  ))
}

fn grade_at(codes: List(String), index: Int) -> String {
  case codes {
    [] -> "G-16"
    _ ->
      case list.drop(codes, index % list.length(codes)) {
        [grade, ..] -> grade
        _ -> "G-16"
      }
  }
}

fn participant_jsons(
  codes: List(String),
  remaining: Int,
  index: Int,
) -> List(json.Json) {
  case remaining {
    value if value > 0 -> [
      json.object([
        #("grade_code", json.string(grade_at(codes, index))),
        #("status", json.string("confirmed")),
      ]),
      ..participant_jsons(codes, remaining - 1, index + 1)
    ]
    _ -> []
  }
}

/// Отправляет только грейды и агрегаты: никаких имён, окладов и тем повестки.
pub fn preflight_meeting(
  meeting_id: String,
  confirmed: Int,
  required: Int,
  duration_minutes: Int,
  grade_codes: String,
  on_result: fn(Result(MeetingPreflight, ApiError)) -> msg,
) -> Effect(msg) {
  let codes =
    grade_codes
    |> string.split(",")
    |> list.map(string.trim)
    |> list.filter(fn(code) { code != "" })

  let participants = participant_jsons(codes, confirmed, 0)

  let body_json =
    json.object([
      #("meeting_id", json.string(meeting_id)),
      #("duration_minutes", json.int(duration_minutes)),
      #("confirmed", json.int(confirmed)),
      #("required", json.int(required)),
      #("duplicates", json.int(0)),
      #("agenda", json.bool(True)),
      #("participants", json.array(from: participants, of: fn(value) { value })),
    ])

  rsvp.post(
    "/api/meetings/preflight",
    body_json,
    rsvp.expect_json(decode_meeting_preflight(), fn(result) {
      on_result(map_error(result))
    }),
  )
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

// ─── Создание совещания (M1–M4) ─────────────────────────────────────────────

pub type MeetingDecision {
  MeetingDecision(result: String, violations: List(String))
}

pub fn decode_meeting_decision() -> decode.Decoder(MeetingDecision) {
  use result <- decode.field("result", decode.string)
  use violations <- decode.field("violations", decode.list(decode.string))

  decode.success(MeetingDecision(result: result, violations: violations))
}

pub fn create_meeting(
  meeting_id: String,
  confirmed: Int,
  required: Int,
  on_result: fn(Result(MeetingDecision, ApiError)) -> msg,
) -> Effect(msg) {
  let body_json =
    json.object([
      #("meeting_id", json.string(meeting_id)),
      #("confirmed", json.int(confirmed)),
      #("required", json.int(required)),
      #("agenda", json.bool(True)),
    ])

  rsvp.post(
    "/api/meetings",
    body_json,
    rsvp.expect_json(decode_meeting_decision(), fn(result) {
      on_result(map_error(result))
    }),
  )
}

// ─── Создание документа (Задача 52.1) ───────────────────────────────────────

/// Результат прохождения шлюза проверок 32 фронтиров.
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
