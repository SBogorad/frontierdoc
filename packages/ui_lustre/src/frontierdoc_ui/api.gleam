//// УКЛАД (FrontierDoc) — Типобезопасный HTTP-клиент на rsvp 2.x для Gleam + Lustre 5.
//// Выровнено 1-в-1 с SSOT Лапласа r2 (contracts/cms_group_command_api_v1.json v1.1.0).
//// Гарантирует строгое разделение каналов Cookie+X-CSRF-Token XOR Authorization: Bearer.

import frontierdoc_ui/types.{
  type AuthChannel, type CmsCommand, type PreviewDiff, type Role, AddMember,
  ArchiveGroup, BearerAgent, CookieCsrf, CreateGroup, Guest, PreviewDiff,
  ProjectGroup, RemoveMember, SetRole, TrainingGroup, role_from_wire,
  role_to_wire,
}
import gleam/dynamic/decode
import gleam/http.{type Method, Get, Patch, Post}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/result
import lustre/effect.{type Effect}
import rsvp

// ─── Минимальный JS FFI (браузерное окружение) ───────────────────────────────

@external(javascript, "../frontierdoc_ui_ffi.mjs", "read_csrf_cookie")
pub fn read_csrf_cookie() -> String

@external(javascript, "../frontierdoc_ui_ffi.mjs", "read_bearer_token")
pub fn read_bearer_token() -> String

@external(javascript, "../frontierdoc_ui_ffi.mjs", "current_origin")
pub fn current_origin() -> String

@external(javascript, "../frontierdoc_ui_ffi.mjs", "register_sw")
pub fn register_sw() -> Bool

// ─── Типы ответов API ────────────────────────────────────────────────────────

pub type ApiError {
  NetworkError
  DecodeError(String)
  ServerRejected(String)
}

pub type AuthProfile {
  AuthProfile(display_name: String, role: Role, csrf_token: String)
}

pub type AssistantReply {
  AssistantReply(answer: String, pii_tokenized: Bool)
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
    Error(rsvp.JsonError(_)) ->
      Error(DecodeError("Не удалось разобрать JSON-ответ сервера."))
    Error(rsvp.UnhandledResponse(_)) ->
      Error(ServerRejected("Сервер отклонил запрос или вернул ошибку."))
    Error(_) -> Error(NetworkError)
  }
}

// ─── Сериализация команд Command API ─────────────────────────────────────────

pub fn encode_command(cmd: CmsCommand) -> json.Json {
  case cmd {
    CreateGroup(title, kind) ->
      json.object([
        #("action", json.string("create_group")),
        #("title", json.string(title)),
        #(
          "kind",
          json.string(case kind {
            ProjectGroup -> "project"
            TrainingGroup -> "training"
          }),
        ),
      ])
    AddMember(group_id, target_user_id, role) ->
      json.object([
        #("action", json.string("add_member")),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("role", json.string(role_to_wire(role))),
      ])
    RemoveMember(group_id, target_user_id, reason) ->
      json.object([
        #("action", json.string("remove_member")),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("reason", json.string(reason)),
      ])
    SetRole(group_id, target_user_id, new_role, reason) ->
      json.object([
        #("action", json.string("set_role")),
        #("group_id", json.string(group_id)),
        #("target_user_id", json.string(target_user_id)),
        #("new_role", json.string(role_to_wire(new_role))),
        #("reason", json.string(reason)),
      ])
    ArchiveGroup(group_id, reason) ->
      json.object([
        #("action", json.string("archive_group")),
        #("group_id", json.string(group_id)),
        #("reason", json.string(reason)),
      ])
  }
}

// ─── Декодеры JSON ───────────────────────────────────────────────────────────

fn decode_auth_profile() -> decode.Decoder(AuthProfile) {
  use display_name <- decode.optional_field(
    "display_name",
    "Участник",
    decode.string,
  )
  use role_wire <- decode.optional_field("role", "member", decode.string)
  use csrf_token <- decode.optional_field("csrf_token", "", decode.string)
  decode.success(AuthProfile(
    display_name: display_name,
    role: role_from_wire(role_wire),
    csrf_token: csrf_token,
  ))
}

fn decode_preview_diff(commands: List(CmsCommand)) -> decode.Decoder(PreviewDiff) {
  use token <- decode.field("preview_diff_token", decode.string)
  use sha256 <- decode.optional_field("preview_diff_sha256", "", decode.string)
  use reason <- decode.optional_field(
    "reason",
    "Подтверждено руководителем группы",
    decode.string,
  )
  decode.success(PreviewDiff(
    token: token,
    sha256: sha256,
    commands: commands,
    reason: reason,
  ))
}

fn decode_assistant_reply() -> decode.Decoder(AssistantReply) {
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
  decode.success(AssistantReply(answer: answer, pii_tokenized: pii_tokenized))
}

fn decode_status_message() -> decode.Decoder(String) {
  use msg <- decode.optional_field("message", "Операция выполнена.", decode.string)
  decode.success(msg)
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
  commands: List(CmsCommand),
  on_result: fn(Result(PreviewDiff, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([#("commands", json.array(commands, encode_command))])
    |> json.to_string
  let req = build_request(Post, "/api/cms/commands/preview", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_preview_diff(commands), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn plan_ai_admin(
  channel: AuthChannel,
  instruction: String,
  fallback_commands: List(CmsCommand),
  on_result: fn(Result(PreviewDiff, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([#("instruction", json.string(instruction))])
    |> json.to_string
  let req = build_request(Post, "/api/cms/ai-admin/plan", channel, body)
  rsvp.send(
    req,
    rsvp.expect_json(decode_preview_diff(fallback_commands), fn(res) {
      on_result(map_rsvp_error(res))
    }),
  )
}

pub fn execute_commands(
  channel: AuthChannel,
  preview: PreviewDiff,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  let body =
    json.object([
      #("commands", json.array(preview.commands, encode_command)),
      #("preview_diff_token", json.string(preview.token)),
      #("preview_diff_sha256", json.string(preview.sha256)),
      #("confirmed_by_human", json.bool(True)),
      #("reason", json.string(preview.reason)),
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

pub fn save_s01_document(
  channel: AuthChannel,
  doc_id: String,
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
      #("title", json.string(title)),
      #("body", json.string(body_text)),
      #("allow_ai_read", json.bool(allow_ai_read)),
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

pub fn archive_s01_document(
  channel: AuthChannel,
  doc_id: String,
  expected_version: Int,
  reason: String,
  on_result: fn(Result(String, ApiError)) -> msg,
) -> Effect(msg) {
  // S01-EP-09/10: physical DELETE is unconditionally 405; archive via POST.
  let path = "/api/s01/documents/" <> doc_id <> "/archive"
  let payload =
    json.object([
      #("expected_version", json.int(expected_version)),
      #("reason", json.string(reason)),
    ])
    |> json.to_string
  let req = build_request(Post, path, channel, payload)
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
      #("doc_ids", json.array(list.filter(doc_ids, fn(d) { d != "" }), json.string)),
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
