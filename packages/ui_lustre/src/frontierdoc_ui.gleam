//// УКЛАД (FrontierDoc) — Единый фронтенд на Gleam + Lustre 5 (`lustre.application`)
//// Модель MVU + Effect(Msg) (rsvp HTTP), 0 innerHTML (защита от XSS по конструкции),
//// ADR-003+ (<= 3 основных действий на экран, 0 жаргона вне «Для проверяющего»).

import frontierdoc_ui/api.{
  type ApiError, type AssistantReply, type AuthProfile, DecodeError,
  NetworkError, ServerRejected,
}
import frontierdoc_ui/types.{
  type AssistantMessage, type AuthChannel, type DocStatus, type PreviewDiff,
  type Role, type Tab, Archived, AssistantMessage, BearerAgent, CookieCsrf,
  Draft, GroupAdmin, Guest, InApproval, Owner, RemoveMember, TabAuth, TabGroups,
  TabMessages, TabS01, TabS16, doc_status_ru, requires_preview_and_confirmation,
  role_label_ru, role_rank,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event

pub type Model {
  Model(
    active_tab: Tab,
    auth_channel: AuthChannel,
    user_display_name: String,
    user_role: Role,
    login_input: String,
    invite_input: String,
    ai_admin_instruction: String,
    pending_preview: Option(PreviewDiff),
    doc_id: String,
    doc_version: Int,
    doc_title: String,
    doc_body: String,
    doc_status: DocStatus,
    doc_allow_ai: Bool,
    assistant_open: Bool,
    assistant_input: String,
    assistant_messages: List(AssistantMessage),
    busy: Bool,
    notice: Option(String),
  )
}

pub type Msg {
  SelectTab(Tab)
  UpdateLoginInput(String)
  UpdateInviteInput(String)
  SubmitLogin
  ApiAuthLoaded(Result(AuthProfile, ApiError))
  Logout
  ApiLoggedOut(Result(String, ApiError))
  UpdateAiAdminInstruction(String)
  RequestAiAdminPlan
  ApiPreviewReady(Result(PreviewDiff, ApiError))
  ConfirmPreviewDiff
  ApiCommandExecuted(Result(String, ApiError))
  CancelPreviewDiff
  UpdateDocTitle(String)
  UpdateDocBody(String)
  ToggleDocAllowAi(Bool)
  SaveDocDraft
  ApiDocSaved(Result(String, ApiError))
  ArchiveDoc
  ApiDocArchived(Result(String, ApiError))
  ToggleAssistant
  UpdateAssistantInput(String)
  SendAssistantPrompt
  ApiAssistantReplied(Result(AssistantReply, ApiError))
}

fn detect_initial_channel() -> AuthChannel {
  let csrf = api.read_csrf_cookie()
  case csrf {
    "" ->
      case api.read_bearer_token() {
        "" -> Guest
        token -> BearerAgent(token: token)
      }
    token -> CookieCsrf(csrf_token: token)
  }
}

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let _ = api.register_sw()
  let channel = detect_initial_channel()
  let model =
    Model(
      active_tab: TabS01,
      auth_channel: channel,
      user_display_name: "Гость",
      user_role: Owner,
      login_input: "",
      invite_input: "",
      ai_admin_instruction: "",
      pending_preview: None,
      doc_id: "DOC-S01-2026-0042",
      doc_version: 1,
      doc_title: "Служебная записка о порядке электронного согласования",
      doc_body: "Предлагается закрепить единый маршрут согласования документов в рабочей группе.",
      doc_status: InApproval,
      doc_allow_ai: True,
      assistant_open: False,
      assistant_input: "",
      assistant_messages: [
        AssistantMessage(
          from_user: False,
          text: "Я ваш личный помощник. Вижу только ваши группы и документы, ПДн защищаются на сервере (152-ФЗ), подпись документов за человека заблокирована (63-ФЗ).",
          is_warning: False,
        ),
      ],
      busy: False,
      notice: None,
    )
  #(model, api.fetch_me(channel, ApiAuthLoaded))
}

fn format_api_error(err: ApiError) -> String {
  case err {
    NetworkError -> "Сервер недоступен. Проверьте подключение."
    DecodeError(msg) -> msg
    ServerRejected(msg) -> msg
  }
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    SelectTab(tab) -> #(Model(..model, active_tab: tab, notice: None), effect.none())
    UpdateLoginInput(val) -> #(Model(..model, login_input: val), effect.none())
    UpdateInviteInput(val) -> #(Model(..model, invite_input: val), effect.none())
    SubmitLogin -> #(
      Model(..model, busy: True, notice: Some("Выполняется вход...")),
      api.login(
        model.auth_channel,
        model.login_input,
        model.invite_input,
        ApiAuthLoaded,
      ),
    )
    ApiAuthLoaded(Ok(profile)) -> {
      let next_channel = case profile.csrf_token {
        "" -> model.auth_channel
        token -> CookieCsrf(csrf_token: token)
      }
      #(
        Model(
          ..model,
          busy: False,
          auth_channel: next_channel,
          user_display_name: profile.display_name,
          user_role: profile.role,
          notice: Some("Профиль загружен: " <> profile.display_name),
        ),
        effect.none(),
      )
    }
    ApiAuthLoaded(Error(err)) -> #(
      Model(..model, busy: False, notice: Some(format_api_error(err))),
      effect.none(),
    )
    Logout -> #(
      Model(..model, busy: True),
      api.logout(model.auth_channel, ApiLoggedOut),
    )
    ApiLoggedOut(_) -> #(
      Model(
        ..model,
        busy: False,
        auth_channel: Guest,
        user_display_name: "Гость",
        pending_preview: None,
        notice: Some("Сессия завершена."),
      ),
      effect.none(),
    )
    UpdateAiAdminInstruction(val) -> #(
      Model(..model, ai_admin_instruction: val),
      effect.none(),
    )
    RequestAiAdminPlan -> {
      let fallback_cmd =
        RemoveMember(
          group_id: "grp-sed-core",
          target_user_id: "petrov@uklad.local",
          reason: "По поручению руководителя группы",
        )
      #(
        Model(
          ..model,
          busy: True,
          notice: Some("Запрашиваем серверный предпросмотр плана..."),
        ),
        api.plan_ai_admin(
          model.auth_channel,
          model.ai_admin_instruction,
          [fallback_cmd],
          ApiPreviewReady,
        ),
      )
    }
    ApiPreviewReady(Ok(preview)) -> #(
      Model(
        ..model,
        busy: False,
        pending_preview: Some(preview),
        notice: Some(
          "Подготовлен серверный предпросмотр изменений. Критические действия требуют подтверждения человеком.",
        ),
      ),
      effect.none(),
    )
    ApiPreviewReady(Error(err)) -> #(
      Model(..model, busy: False, notice: Some(format_api_error(err))),
      effect.none(),
    )
    ConfirmPreviewDiff ->
      case model.pending_preview {
        None -> #(
          Model(
            ..model,
            notice: Some("Нет активного серверного предпросмотра для подтверждения."),
          ),
          effect.none(),
        )
        Some(preview) -> #(
          Model(..model, busy: True, notice: Some("Выполняется подтверждённый план...")),
          api.execute_commands(model.auth_channel, preview, ApiCommandExecuted),
        )
      }
    ApiCommandExecuted(Ok(msg_text)) -> #(
      Model(
        ..model,
        busy: False,
        pending_preview: None,
        notice: Some(msg_text),
      ),
      effect.none(),
    )
    ApiCommandExecuted(Error(err)) -> #(
      Model(..model, busy: False, notice: Some(format_api_error(err))),
      effect.none(),
    )
    CancelPreviewDiff -> #(
      Model(
        ..model,
        pending_preview: None,
        notice: Some("Предложенные изменения отменены."),
      ),
      effect.none(),
    )
    UpdateDocTitle(val) -> #(Model(..model, doc_title: val), effect.none())
    UpdateDocBody(val) -> #(Model(..model, doc_body: val), effect.none())
    ToggleDocAllowAi(val) -> #(Model(..model, doc_allow_ai: val), effect.none())
    SaveDocDraft -> #(
      Model(..model, busy: True, notice: Some("Сохраняем документ S-01...")),
      api.save_s01_document(
        model.auth_channel,
        model.doc_id,
        model.doc_title,
        model.doc_body,
        model.doc_allow_ai,
        ApiDocSaved,
      ),
    )
    ApiDocSaved(Ok(msg_text)) -> #(
      Model(..model, busy: False, doc_status: Draft, notice: Some(msg_text)),
      effect.none(),
    )
    ApiDocSaved(Error(err)) -> #(
      Model(..model, busy: False, notice: Some(format_api_error(err))),
      effect.none(),
    )
    ArchiveDoc -> #(
      Model(..model, busy: True, notice: Some("Переносим документ в архив...")),
      api.archive_s01_document(
        model.auth_channel,
        model.doc_id,
        model.doc_version,
        "Архивация через интерфейс УКЛАД",
        ApiDocArchived,
      ),
    )
    ApiDocArchived(Ok(msg_text)) -> #(
      Model(..model, busy: False, doc_status: Archived, notice: Some(msg_text)),
      effect.none(),
    )
    ApiDocArchived(Error(err)) -> #(
      Model(..model, busy: False, notice: Some(format_api_error(err))),
      effect.none(),
    )
    ToggleAssistant -> #(
      Model(..model, assistant_open: !model.assistant_open),
      effect.none(),
    )
    UpdateAssistantInput(val) -> #(
      Model(..model, assistant_input: val),
      effect.none(),
    )
    SendAssistantPrompt -> {
      let prompt = model.assistant_input
      let user_msg =
        AssistantMessage(from_user: True, text: prompt, is_warning: False)
      #(
        Model(
          ..model,
          busy: True,
          assistant_input: "",
          assistant_messages: list.append(model.assistant_messages, [user_msg]),
        ),
        api.ask_assistant(
          model.auth_channel,
          prompt,
          [model.doc_id],
          ApiAssistantReplied,
        ),
      )
    }
    ApiAssistantReplied(Ok(reply)) -> {
      let msg_item =
        AssistantMessage(
          from_user: False,
          text: reply.answer,
          is_warning: !reply.pii_tokenized,
        )
      #(
        Model(
          ..model,
          busy: False,
          assistant_messages: list.append(model.assistant_messages, [msg_item]),
        ),
        effect.none(),
      )
    }
    ApiAssistantReplied(Error(err)) -> {
      let err_item =
        AssistantMessage(
          from_user: False,
          text: format_api_error(err),
          is_warning: True,
        )
      #(
        Model(
          ..model,
          busy: False,
          assistant_messages: list.append(model.assistant_messages, [err_item]),
        ),
        effect.none(),
      )
    }
  }
}

pub fn view(model: Model) -> Element(Msg) {
  html.div([attribute.class("fd-shell")], [
    view_header(model),
    case model.assistant_open {
      True -> view_personal_assistant(model)
      False -> element.none()
    },
    view_tabs(model),
    case model.notice {
      Some(msg) -> html.div([attribute.class("fd-notice")], [html.text(msg)])
      None -> element.none()
    },
    case model.active_tab {
      TabAuth -> view_auth_tab(model)
      TabGroups -> view_groups_tab(model)
      TabS01 -> view_s01_tab(model)
      TabMessages -> view_messages_tab()
      TabS16 -> view_s16_tab()
    },
  ])
}

fn view_header(model: Model) -> Element(Msg) {
  html.header([attribute.class("fd-app-header")], [
    html.div([attribute.class("fd-app-header-inner")], [
      html.div([attribute.class("fd-brand")], [
        html.h1([attribute.class("fd-brand-title")], [
          html.text("УКЛАД · Единый интерфейс Gleam + Lustre"),
        ]),
        html.span([attribute.class("fd-badge")], [
          html.text(
            model.user_display_name <> " · " <> role_label_ru(model.user_role),
          ),
        ]),
      ]),
      html.div([attribute.class("fd-header-actions")], [
        html.button(
          [
            attribute.class("fd-btn fd-btn-quiet"),
            event.on_click(ToggleAssistant),
          ],
          [html.text("Личный ассистент")],
        ),
      ]),
    ]),
  ])
}

fn view_tabs(model: Model) -> Element(Msg) {
  let tab_btn = fn(tab: Tab, label: String) {
    html.button(
      [
        attribute.class("fd-tab"),
        attribute.attribute(
          "aria-selected",
          case model.active_tab == tab {
            True -> "true"
            False -> "false"
          },
        ),
        event.on_click(SelectTab(tab)),
      ],
      [html.text(label)],
    )
  }
  html.nav([attribute.class("fd-nav-tabs")], [
    tab_btn(TabS01, "Документы S-01"),
    tab_btn(TabGroups, "Группы и ИИ-админ"),
    tab_btn(TabS16, "Граф процессов S-16"),
    tab_btn(TabMessages, "Сообщения"),
    tab_btn(TabAuth, "Вход и доступ"),
  ])
}

fn view_auth_tab(model: Model) -> Element(Msg) {
  html.article([attribute.class("fd-card")], [
    html.h2([attribute.class("fd-card-title")], [
      html.text("Вход в рабочее пространство"),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [html.text("Логин или почта")]),
      html.input([
        attribute.class("fd-input"),
        attribute.value(model.login_input),
        event.on_input(UpdateLoginInput),
      ]),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [
        html.text("Код приглашения (необязательно)"),
      ]),
      html.input([
        attribute.class("fd-input"),
        attribute.value(model.invite_input),
        event.on_input(UpdateInviteInput),
      ]),
    ]),
    html.div([attribute.class("fd-hg-actions")], [
      html.button(
        [
          attribute.class("fd-btn fd-btn-primary"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy),
          event.on_click(SubmitLogin),
        ],
        [html.text("Войти")],
      ),
      html.button(
        [
          attribute.class("fd-btn fd-btn-quiet"),
          attribute.disabled(model.busy),
          event.on_click(Logout),
        ],
        [html.text("Выйти")],
      ),
    ]),
    view_auditor_details(
      "Канал: Cookie + X-CSRF-Token (разделён с Bearer на уровне типов); ранг роли: "
      <> int.to_string(role_rank(model.user_role)),
    ),
  ])
}

fn view_groups_tab(model: Model) -> Element(Msg) {
  html.article([attribute.class("fd-card")], [
    html.h2([attribute.class("fd-card-title")], [
      html.text("Группы, роли и ИИ-администратор"),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [
        html.text("Поручение ИИ-администратору обычными словами"),
      ]),
      html.textarea(
        [
          attribute.class("fd-textarea"),
          event.on_input(UpdateAiAdminInstruction),
        ],
        model.ai_admin_instruction,
      ),
    ]),
    html.button(
      [
        attribute.class("fd-btn fd-btn-primary"),
        attribute.attribute("data-primary-action", "1"),
        attribute.disabled(model.busy),
        event.on_click(RequestAiAdminPlan),
      ],
      [html.text("Подготовить план")],
    ),
    case model.pending_preview {
      None -> element.none()
      Some(prev) ->
        html.div([attribute.class("fd-notice fd-notice-warn")], [
          html.strong([], [html.text("Предпросмотр изменений (Preview Diff)")]),
          html.p([], [
            html.text(
              "Команд в плане: "
              <> int.to_string(list.length(prev.commands))
              <> " · критических: "
              <> int.to_string(
                list.length(list.filter(
                  prev.commands,
                  requires_preview_and_confirmation,
                )),
              ),
            ),
          ]),
          html.div([attribute.class("fd-hg-actions")], [
            html.button(
              [
                attribute.class("fd-btn fd-btn-primary"),
                attribute.attribute("data-primary-action", "1"),
                attribute.disabled(model.busy),
                event.on_click(ConfirmPreviewDiff),
              ],
              [html.text("Подтвердить и выполнить")],
            ),
            html.button(
              [
                attribute.class("fd-btn fd-btn-quiet"),
                event.on_click(CancelPreviewDiff),
              ],
              [html.text("Отменить")],
            ),
          ]),
        ])
    },
    view_auditor_details(
      "Единый Command API: create_group, add_member, remove_member, set_role, archive_group; роли 1..5 ("
      <> role_label_ru(GroupAdmin)
      <> "="
      <> int.to_string(role_rank(GroupAdmin))
      <> ")",
    ),
  ])
}

fn view_s01_tab(model: Model) -> Element(Msg) {
  html.article([attribute.class("fd-card")], [
    html.div([attribute.class("fd-card-head")], [
      html.h2([attribute.class("fd-card-title")], [
        html.text("Редактор документа S-01"),
      ]),
      html.span([attribute.class("fd-badge")], [
        html.text("Статус: " <> doc_status_ru(model.doc_status)),
      ]),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [html.text("Название")]),
      html.input([
        attribute.class("fd-input"),
        attribute.value(model.doc_title),
        event.on_input(UpdateDocTitle),
      ]),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [html.text("Текст документа")]),
      html.textarea(
        [attribute.class("fd-textarea"), event.on_input(UpdateDocBody)],
        model.doc_body,
      ),
    ]),
    html.div([attribute.class("fd-field")], [
      html.label([attribute.class("fd-label")], [
        html.input([
          attribute.type_("checkbox"),
          attribute.checked(model.doc_allow_ai),
          event.on_check(ToggleDocAllowAi),
        ]),
        html.text(" Разрешить чтение личным ИИ-ассистентом (152-ФЗ на сервере)"),
      ]),
    ]),
    html.div([attribute.class("fd-hg-actions")], [
      html.button(
        [
          attribute.class("fd-btn fd-btn-primary"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy),
          event.on_click(SaveDocDraft),
        ],
        [html.text("Сохранить изменения")],
      ),
      html.button(
        [
          attribute.class("fd-btn fd-btn-quiet"),
          attribute.disabled(model.busy),
          event.on_click(ArchiveDoc),
        ],
        [html.text("В архив")],
      ),
    ]),
    view_auditor_details(
      "doc_id: "
      <> model.doc_id
      <> " · Статус меняется только по маршруту; подпись — только человек (63-ФЗ / МЧД 003).",
    ),
  ])
}

fn view_messages_tab() -> Element(Msg) {
  html.article([attribute.class("fd-card")], [
    html.h2([attribute.class("fd-card-title")], [html.text("Сообщения СЭД")]),
    html.p([attribute.class("fd-notice")], [
      html.text(
        "Модуль сообщений подключается к /api/messages/inbox и /api/messages/send.",
      ),
    ]),
  ])
}

fn view_s16_tab() -> Element(Msg) {
  html.article([attribute.class("fd-card")], [
    html.h2([attribute.class("fd-card-title")], [
      html.text("Интерактивный граф процессов S-16 (Lustre)"),
    ]),
    html.p([attribute.class("fd-notice")], [
      html.text(
        "Стартовая точка для переноса интерактивного графа процессов S-16 и будущего Live-холста на виртуальный DOM Lustre (ADR-011 / ADR-012).",
      ),
    ]),
  ])
}

fn view_personal_assistant(model: Model) -> Element(Msg) {
  html.section([attribute.class("fd-card")], [
    html.div([attribute.class("fd-card-head")], [
      html.h2([attribute.class("fd-card-title")], [
        html.text("Личный ИИ-ассистент"),
      ]),
      html.span([attribute.class("fd-badge fd-badge-ok")], [
        html.text("Только ваши документы · Без права подписи"),
      ]),
    ]),
    html.div(
      [],
      list.map(model.assistant_messages, fn(m) {
        html.div([attribute.class("fd-notice")], [html.text(m.text)])
      }),
    ),
    html.div([attribute.class("fd-auth-bar")], [
      html.input([
        attribute.class("fd-input"),
        attribute.value(model.assistant_input),
        event.on_input(UpdateAssistantInput),
      ]),
      html.button(
        [
          attribute.class("fd-btn fd-btn-primary"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy),
          event.on_click(SendAssistantPrompt),
        ],
        [html.text("Спросить")],
      ),
    ]),
  ])
}

fn view_auditor_details(text: String) -> Element(Msg) {
  html.details([attribute.attribute("data-auditor-details", "1")], [
    html.summary([attribute.class("fd-label")], [
      html.text("Для проверяющего"),
    ]),
    html.div([attribute.class("fd-notice")], [html.text(text)]),
  ])
}

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#fd-lustre-root", Nil)
  Nil
}
