//// УКЛАД (FrontierDoc) — Типобезопасный HTTP-клиент на rsvp 2.x поверх frontierdoc_shared_contracts (Волна 2.3 / v3).
//// Поддерживает Auth (/api/auth/*), CMS (/api/cms/*), S-01 (/api/s01/documents*),
//// Сообщения (/api/messages/inbox, /api/messages/send), S-16 (/api/s16/graph/state, /api/s16/analyze)
//// и Личного ИИ-помощника (/api/ai/assistant/chat).

import frontierdoc_shared_contracts/audit.{type MerkleAuditReceipt}
import frontierdoc_shared_contracts/commands
import frontierdoc_shared_contracts/documents
import frontierdoc_shared_contracts/envelope
import frontierdoc_shared_contracts/errors.{type ApiErrorCode}
import frontierdoc_shared_contracts/groups
import frontierdoc_shared_contracts/preview.{
  type AssistantReplyMeta, type PreviewDiff, AssistantReplyMeta, PreviewDiff,
}
import frontierdoc_shared_contracts/roles.{type Role}
import frontierdoc_ui/types.{
  type AuthChannel, type CmsCommand, type InboxMessage, type PendingPlan,
  type S01LoadedDoc, AddMemberCmd, ArchiveGroupCmd, BearerAgent, CookieCsrf,
  CreateGroupCmd, Guest, InboxMessage, PendingPlan, RemoveMemberCmd,
  S01LoadedDoc, SetRoleCmd, command_kind, parse_doc_status_wire,
  parse_role_wire,
}
import gleam/dynamic/decode
import gleam/http.{type Method, Get, Patch, Post}
import gleam/http/request
import gleam/http/response
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import lustre/effect.{type Effect}
import rsvp

// ─── Минимальный JS FFI (браузерное окружение) ───────────────────────────────

@external(javascript, "../frontierdoc_ui_ffi.mjs", "read_csrf_cookie")
pub fn read_csrf_cookie() -> String {
  ""
}

@external(javascript, "../frontierdoc_ui_ffi.mjs", "read_bearer_token")
pub fn read_bearer_token() -> String {
  ""
}

@external(javascript, "../frontierdoc_ui_ffi.mjs", "save_bearer_token")
pub fn save_bearer_token(_token: String) -> Nil {
  Nil
}

@external(javascript, "../frontierdoc_ui_ffi.mjs", "clear_bearer_token")
pub fn clear_bearer_token() -> Nil {
  Nil
}

@external(javascript, "../frontierdoc_ui_ffi.mjs", "current_origin")
pub fn current_origin() -> String {
  "http://127.0.0.1"
}

// ─── Типы ответов и единые ошибки API (ApiErrorCode -> error_message_ru) ─────

pub type ApiError {
  NetworkError
  DecodeError(String)
  ContractError(ApiErrorCode)
  ServerRejected(String)
}

/// Единое человекопонятное сообщение об ошибке на русском (ADR-012 §3.2).
pub fn api_error_message_ru(err: ApiError) -> String {
  case err {
    NetworkError -> "Сервер недоступен. Проверьте подключение."
    DecodeError(msg) -> msg
    ContractError(code) -> errors.error_message_ru(code)
    ServerRejected(msg) -> msg
  }
}

/// Разбор канонического error_code из JSON-ответа через frontierdoc_shared_contracts/envelope.
pub fn decode_contract_error(raw_json: String) -> Option(ApiErrorCode) {
  case envelope.decode_error_code(raw_json) {
    Ok(code) -> Some(code)
    Error(_) -> None
  }
}

pub type AuthProfile {
  AuthProfile(display_name: String, role: Role, csrf_token: String)
}

pub type AssistantReply {
  AssistantReply(
    answer: String,
    meta: AssistantReplyMeta,
    receipt: Option(MerkleAuditReceipt),
  )
}

// ─── Построение HTTP-запроса с жёсткой разводкой Cookie+CSRF XOR Bearer ──────

pub fn build_request(
  method: Method,
  path: String,
  channel: AuthChannel,
  body: String,
) -> request.Request(String) {
  let base =
    request.to(current_origin() <> path)
    |> result.unwrap(request.new() |> request.set_path(path))
    |> request.set_method(method)
    |> request.set_header("accept", "application/json")
    |> apply_auth_channel(channel)

  case body {
    "" -> base
    payload ->
      base
      |> request.set_header("content-type", "application/json")
      |> request.set_body(payload)
  }
}

/// Единственная точка добавления заголовка аутентификации.
/// Невозможно одновременно отправить X-CSRF-Token и Authorization: Bearer.
pub fn apply_auth_channel(
  req: request.Request(String),
  channel: AuthChannel,
) -> request.Request(String) {
  case channel {
    Guest -> req
    CookieCsrf(csrf_token) ->
      case csrf_token {
        "" -> req
        token -> request.set_header(req, "x-csrf-token", token)
      }
    BearerAgent(token) ->
      case token {
        "" -> req
        t -> request.set_header(req, "authorization", "Bearer " <> t)
      }
  }
}

fn map_rsvp_error(res: Result(a, rsvp.Error(String))) -> Result(a, ApiError) {
  case res {
    Ok(value) -> Ok(value)
    Error(rsvp.HttpError(response.Response(status: status, body: body, ..))) ->
      case decode_contract_error(body) {
        Some(code) -> Error(ContractError(code))
        None ->
          case status {
            401 ->
              Error(ServerRejected(
                "Требуется вход в систему (401). Выполните вход на вкладке «Вход и доступ».",
              ))
            403 -> Error(ServerRejected("Доступ запрещён (403)."))
            404 ->
              Error(ServerRejected(
                "Документ не найден или доступ запрещён (404).",
              ))
            405 ->
              Error(ServerRejected(
                "Операция запрещена политикой системы (405).",
              ))
            _ ->
              Error(ServerRejected(
                "Сервер отклонил запрос или вернул ошибку.",
              ))
          }
      }
    Error(rsvp.JsonError(_)) ->
      Error(DecodeError("Не удалось разобрать JSON-ответ сервера."))
    Error(rsvp.UnhandledResponse(_)) ->
      Error(ServerRejected("Сервер отклонил запрос или вернул ошибку."))
    Error(_) -> Error(NetworkError)
  }
}

// ─── Сериализация команд Command API (commands + groups + roles) ─────────────

pub fn encode_command(cmd: CmsCommand) -> json.Json {
  let action = commands.to_wire_command(command_kind(cmd))
  case cmd {
    CreateGroupCmd(title, kind) ->
      json.object([
        #("action", json.string(action)),
        #("title", json.string(title)),
        #("kind", json.string(groups.to_wire_group_kind(kind))),
      ])
    AddMemberCmd(group_id, target_user_id, role) ->
      json.object([
        #("action", json.string(action)),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("role", json.string(roles.to_wire_role(role))),
      ])
    RemoveMemberCmd(group_id, target_user_id, reason) ->
      json.object([
        #("action", json.string(action)),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("reason", json.string(reason)),
      ])
    SetRoleCmd(group_id, target_user_id, new_role, reason) ->
      json.object([
        #("action", json.string(action)),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("new_role", json.string(roles.to_wire_role(new_role))),
        #("reason", json.string(reason)),
      ])
    ArchiveGroupCmd(group_id, reason) ->
      json.object([
        #("action", json.string(action)),
        #("group_id", json.string(group_id)),
        #("reason", json.string(reason)),
      ])
  }
}

// ─── Декодеры JSON с поддержкой серверной обёртки { ok, data } ───────────────

pub fn decode_envelope(inner: decode.Decoder(a)) -> decode.Decoder(a) {
  let wrapped = {
    use _ok <- decode.field("ok", decode.bool)
    use payload <- decode.field("data", inner)
    decode.success(payload)
  }
  decode.one_of(wrapped, or: [inner])
}

pub fn decode_auth_profile() -> decode.Decoder(AuthProfile) {
  let inner = {
    use display_name <- decode.optional_field(
      "display_name",
      "Участник",
      decode.string,
    )
    use role_wire <- decode.optional_field("role", "member", decode.string)
    use csrf_token <- decode.optional_field("csrf_token", "", decode.string)
    decode.success(AuthProfile(
      display_name: display_name,
      role: parse_role_wire(role_wire),
      csrf_token: csrf_token,
    ))
  }
  decode_envelope(inner)
}

pub fn decode_pending_plan(
  commands_list: List(CmsCommand),
) -> decode.Decoder(PendingPlan) {
  let inner = {
    use token <- decode.field("preview_diff_token", decode.string)
    use sha256 <- decode.optional_field("preview_diff_sha256", "", decode.string)
    use reason <- decode.optional_field(
      "reason",
      "Подтверждено руководителем группы",
      decode.string,
    )
    let diff: PreviewDiff =
      PreviewDiff(
        preview_diff_token: token,
        preview_diff_sha256: sha256,
        reason: reason,
      )
    decode.success(PendingPlan(diff: diff, commands: commands_list))
  }
  decode_envelope(inner)
}

pub fn decode_assistant_reply() -> decode.Decoder(AssistantReply) {
  let inner = {
    use answer <- decode.optional_field(
      "answer",
      "Запрос обработан сервером в рамках ваших прав доступа.",
      decode.string,
    )
    use pii_tokenized <- decode.optional_field(
      "pii_tokenized",
      True,
      decode.bool,
    )
    use redacted_count <- decode.optional_field(
      "redacted_count",
      0,
      decode.int,
    )
    decode.success(AssistantReply(
      answer: answer,
      meta: AssistantReplyMeta(
        pii_tokenized: pii_tokenized,
        redacted_count: redacted_count,
      ),
      receipt: None,
    ))
  }
  decode_envelope(inner)
}

pub fn decode_status_message() -> decode.Decoder(String) {
  let inner = {
    use msg <- decode.optional_field(
      "message",
      "Операция выполнена.",
      decode.string,
    )
    decode.success(msg)
  }
  decode_envelope(inner)
}

pub fn decode_inbox_message() -> decode.Decoder(InboxMessage) {
  use id <- decode.optional_field("id", "", decode.string)
  use sender <- decode.optional_field("sender", "Система", decode.string)
  use recipient <- decode.optional_field("recipient", "", decode.string)
  use subject <- decode.optional_field("subject", "Без темы", decode.string)
  use body <- decode.optional_field("body", "", decode.string)
  use created_at <- decode.optional_field("created_at", "", decode.string)
  decode.success(InboxMessage(
    id: id,
    sender: sender,
    recipient: recipient,
    subject: subject,
    body: body,
    created_at: created_at,
  ))
}

pub fn decode_inbox_list() -> decode.Decoder(List(InboxMessage)) {
  let from_items = {
    use items <- decode.field("items", decode.list(decode_inbox_message()))
    decode.success(items)
  }
  let from_messages = {
    use items <- decode.field("messages", decode.list(decode_inbox_message()))
    decode.success(items)
  }
  let inner =
    decode.one_of(from_items, or: [
      from_messages,
      decode.list(decode_inbox_message()),
    ])
  decode_envelope(inner)
}

pub fn decode_s01_loaded_doc() -> decode.Decoder(S01LoadedDoc) {
  let inner = {
    use doc_id <- decode.optional_field("doc_id", "", decode.string)
    use title <- decode.optional_field("title", "", decode.string)
    use body <- decode.optional_field("body", "", decode.string)
    use doc_type <- decode.optional_field(
      "doc_type",
      "служебная_записка",
      decode.string,
    )
    use group_id <- decode.optional_field("group_id", "grp-alpha", decode.string)
    use status_wire <- decode.optional_field("status", "draft", decode.string)
    use allow_ai <- decode.optional_field(
      "agent_processing_allowed",
      True,
      decode.bool,
    )
    decode.success(S01LoadedDoc(
      doc_id: doc_id,
      title: title,
      body: body,
      doc_type: doc_type,
      group_id: group_id,
      status: parse_doc_status_wire(status_wire),
      allow_ai_read: allow_ai,
    ))
  }
  let nested = {
    use doc <- decode.field("document", inner)
    decode.success(doc)
  }
  decode_envelope(decode.one_of(nested, or: [inner]))
}

// ─── Auth API (/api/auth/*) ──────────────────────────────────────────────────

pub fn fetch_me(
  channel: AuthChannel,
  on_result: fn(Result(AuthProfile, ApiError)) -> msg,
) -> Effect(msg) {
  let req = build_request(Get, "/api/auth/me", channel, "")
  rsvp.send(
    req,
    rsvp.expect_json(decode_auth_profile(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn login(
  channel: AuthChannel,
  login_value: String,
  password: String,
  invite_code: String,
  on_result: fn(Result(AuthProfile, ApiError)) -> msg,
) -> Effect(msg) {
  let path = case invite_code {
    "" -> "/api/auth/login"
    _ -> "/api/auth/invite/accept"
  }
  let body =
    json.object([
      #("login", json.string(login_value)),
      #("password", json.string(password)),
      #("invite_code", json.string(invite_code)),
    ])
    |> json.to_string
  let req = build_request(Post, path, channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_auth_profile(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn register(
  channel: AuthChannel,
  login_value: String,
  display_name: String,
  password: String,
  on_result: fn(Result(AuthProfile, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([
      #("login", json.string(login_value)),
      #("display_name", json.string(display_name)),
      #("password", json.string(password)),
    ])
    |> json.to_string
  let req = build_request(Post, "/api/auth/register", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_auth_profile(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn logout(
  channel: AuthChannel,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let req = build_request(Post, "/api/auth/logout", channel, "{}")
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

// ─── CMS Group Command API & AI Admin (/api/cms/*) ───────────────────────────

pub fn preview_commands(
  channel: AuthChannel,
  commands_list: List(CmsCommand),
  on_result: fn(Result(PendingPlan, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([#("commands", json.array(commands_list, encode_command))])
    |> json.to_string
  let req = build_request(Post, "/api/cms/commands/preview", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_pending_plan(commands_list), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn plan_ai_admin(
  channel: AuthChannel,
  instruction: String,
  fallback_commands: List(CmsCommand),
  on_result: fn(Result(PendingPlan, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([#("instruction", json.string(instruction))])
    |> json.to_string
  let req = build_request(Post, "/api/cms/ai-admin/plan", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_pending_plan(fallback_commands), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn execute_commands(
  channel: AuthChannel,
  plan: PendingPlan,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([
      #("commands", json.array(plan.commands, encode_command)),
      #("preview_diff_token", json.string(plan.diff.preview_diff_token)),
      #("preview_diff_sha256", json.string(plan.diff.preview_diff_sha256)),
      #("confirmed_by_human", json.bool(True)),
      #("reason", json.string(plan.diff.reason)),
    ])
    |> json.to_string
  let req = build_request(Post, "/api/cms/commands", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

// ─── S-01 Document Editor API (/api/s01/documents*) ──────────────────────────

pub fn fetch_s01_document(
  channel: AuthChannel,
  doc_id: String,
  on_result: fn(Result(S01LoadedDoc, ApiError)) -> msg,
) -> Effect(msg) {
  let req = build_request(Get, "/api/s01/documents/" <> doc_id, channel, "")
  rsvp.send(
    req,
    rsvp.expect_json(decode_s01_loaded_doc(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn save_s01_document(
  channel: AuthChannel,
  doc_id: String,
  doc_type: String,
  group_id: String,
  title: String,
  body_text: String,
  allow_ai_read: Bool,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let #(method, path) = case doc_id {
    "" -> #(Post, "/api/s01/documents")
    id -> #(Patch, "/api/s01/documents/" <> id <> "/body")
  }
  let payload =
    json.object([
      #("doc_type", json.string(doc_type)),
      #("group_id", json.string(group_id)),
      #("title", json.string(title)),
      #("body", json.string(body_text)),
      #("agent_processing_allowed", json.bool(allow_ai_read)),
    ])
    |> json.to_string
  let req = build_request(method, path, channel, payload)
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

/// Канонический маршрут архивации S-01 из frontierdoc_shared_contracts/documents.
pub fn archive_s01_document(
  channel: AuthChannel,
  doc_id: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let payload =
    json.object([#("reason", json.string("archived_by_user"))])
    |> json.to_string
  let req =
    build_request(Post, documents.archive_route_path(doc_id), channel, payload)
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

/// Канонический маршрут восстановления S-01 из frontierdoc_shared_contracts/documents.
pub fn restore_s01_document(
  channel: AuthChannel,
  doc_id: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let req =
    build_request(Post, documents.restore_route_path(doc_id), channel, "{}")
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

// ─── Messages API (/api/messages/inbox & /api/messages/send) ─────────────────

pub fn fetch_inbox(
  channel: AuthChannel,
  on_result: fn(Result(List(InboxMessage), ApiError)) -> msg,
) -> Effect(msg) {
  let req = build_request(Get, "/api/messages/inbox", channel, "")
  rsvp.send(
    req,
    rsvp.expect_json(decode_inbox_list(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn send_message(
  channel: AuthChannel,
  recipient: String,
  subject: String,
  body_text: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let payload =
    json.object([
      #("to", json.string(recipient)),
      #("recipient", json.string(recipient)),
      #("subject", json.string(subject)),
      #("body", json.string(body_text)),
    ])
    |> json.to_string
  let req = build_request(Post, "/api/messages/send", channel, payload)
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

// ─── S-16 Process Graph API (/api/s16/graph/state & /api/s16/analyze) ────────

pub fn fetch_s16_graph_state(
  channel: AuthChannel,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let req = build_request(Get, "/api/s16/graph/state", channel, "")
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn analyze_s16_impact(
  channel: AuthChannel,
  node_id: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let payload =
    json.object([#("node_code", json.string(node_id))])
    |> json.to_string
  let req = build_request(Post, "/api/s16/analyze", channel, payload)
  rsvp.send(
    req,
    rsvp.expect_json(decode_status_message(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

// ─── Personal AI Assistant API (/api/ai/assistant/chat) ──────────────────────

pub fn ask_assistant(
  channel: AuthChannel,
  prompt: String,
  doc_ids: List(String),
  on_result: fn(Result(AssistantReply, ApiError)) -> msg,
) -> Effect(msg) {
  let payload =
    json.object([
      #("prompt", json.string(prompt)),
      #(
        "doc_ids",
        json.array(list.filter(doc_ids, fn(d) { d != "" }), json.string),
      ),
    ])
    |> json.to_string
  let req = build_request(Post, "/api/ai/assistant/chat", channel, payload)
  rsvp.send(
    req,
    rsvp.expect_json(decode_assistant_reply(), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}
