//// УКЛАД (FrontierDoc) — Единый фронтенд на Gleam + Lustre 5 (Волна 2.2: единые контракты groups/preview/audit + DLP 152-ФЗ + Merkle-квитанция).
//// Все 4 экрана Этапа 1 + видимая защита 152-ФЗ (redacted_count) и криптографическая квитанция MerkleAuditReceipt
//// в блоке «Для проверяющего» (строго по ADR-003+).

import frontierdoc_shared_contracts/audit.{
  type DlpGateStatus, type MerkleAuditReceipt,
}
import frontierdoc_shared_contracts/documents.{
  type DocStatus, Archived, Draft, InReview, Signed,
}
import frontierdoc_shared_contracts/errors.{
  AiEsignatureForbidden, DelegationEscalationForbidden, PreviewTokenRequired,
}
import frontierdoc_shared_contracts/groups.{
  type GroupKind, ProjectGroup, TrainingGroup,
}
import frontierdoc_shared_contracts/preview
import frontierdoc_shared_contracts/roles.{
  type Role, Editor, GroupAdmin, Member, Owner, Student, Viewer,
}
import frontierdoc_ui/action_cards.{type ActionCard}
import frontierdoc_ui/api.{
  type ApiError, type AssistantReply, type AuthProfile, ContractError,
}
import frontierdoc_ui/types.{
  type AssistantMessage, type AuthChannel, type AuthMode, type CmsCommand,
  type GroupMember, type GroupSummary, type PendingPlan, type S01Mode, type Tab,
  AddMemberCmd, ArchiveGroupCmd, AssistantMessage, BearerAgent, CookieCsrf,
  CreateGroupCmd, GroupMember, GroupSummary, Guest, ModeInvite, ModeLogin,
  ModeRegister, RemoveMemberCmd, S01Create, S01Edit, SetRoleCmd, TabAuth,
  TabGroups, TabMessages, TabS01, TabS16,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/event

pub type Model {
  Model(
    active_tab: Tab,
    auth_mode: AuthMode,
    channel: AuthChannel,
    user_display_name: String,
    user_role: Role,
    login_input: String,
    display_name_input: String,
    password_input: String,
    invite_code_input: String,
    bearer_input: String,
    groups: List(GroupSummary),
    selected_group_id: String,
    new_group_title: String,
    new_group_kind: GroupKind,
    manual_target_user: String,
    manual_target_role: Role,
    manual_reason: String,
    ai_admin_prompt: String,
    pending_plan: Option(PendingPlan),
    s01_mode: S01Mode,
    s01_doc_id: String,
    s01_doc_type: String,
    s01_group_id: String,
    s01_title: String,
    s01_body: String,
    s01_status: DocStatus,
    s01_allow_ai_read: Bool,
    assistant_open: Bool,
    assistant_prompt: String,
    assistant_doc_scope: String,
    assistant_messages: List(AssistantMessage),
    assistant_cards: List(ActionCard),
    last_audit_receipt: Option(MerkleAuditReceipt),
    last_dlp_status: Option(DlpGateStatus),
    busy: Bool,
    status_notice: String,
    error_notice: String,
  )
}

pub type Msg {
  SelectTab(Tab)
  SelectAuthMode(AuthMode)
  UpdateLogin(String)
  UpdateDisplayName(String)
  UpdatePassword(String)
  UpdateInviteCode(String)
  UpdateBearer(String)
  SwitchToCookieChannel
  SwitchToBearerChannel
  SubmitAuth
  SubmitLogout
  AuthMeFinished(Result(AuthProfile, ApiError))
  AuthActionFinished(Result(AuthProfile, ApiError))
  LogoutFinished(Result(String, ApiError))
  SelectGroup(String)
  UpdateNewGroupTitle(String)
  UpdateNewGroupKind(GroupKind)
  UpdateManualTargetUser(String)
  UpdateManualTargetRole(Role)
  UpdateManualReason(String)
  RequestManualPreview(CmsCommand)
  UpdateAiAdminPrompt(String)
  RequestAiAdminPlan
  PreviewReady(Result(PendingPlan, ApiError))
  ConfirmPreviewExecution
  CancelPreview
  CommandExecuted(Result(String, ApiError))
  SelectS01Mode(S01Mode)
  UpdateS01DocId(String)
  UpdateS01DocType(String)
  UpdateS01GroupId(String)
  UpdateS01Title(String)
  UpdateS01Body(String)
  ToggleS01AiRead
  SaveS01Document
  ArchiveS01Document
  RestoreS01Document
  S01Saved(Result(String, ApiError))
  S01Archived(Result(String, ApiError))
  S01Restored(Result(String, ApiError))
  ToggleAssistant
  UpdateAssistantPrompt(String)
  UpdateAssistantDocScope(String)
  AskPersonalAssistant
  AssistantReplied(Result(AssistantReply, ApiError))
  RecordAuditReceipt(MerkleAuditReceipt)
  RecordDlpStatus(DlpGateStatus)
  AddActionCard(ActionCard)
  DismissActionCard(String)
  ApplyActionCardS01Draft(String, String, String, Bool)
  OpenS16FromCard(String)
}

fn default_groups() -> List(GroupSummary) {
  [
    GroupSummary(
      id: "grp-alpha",
      title: "Проектная группа «Альфа»",
      kind: ProjectGroup,
      archived: False,
      members: [
        GroupMember("u-anna", "Анна Петрова", GroupAdmin),
        GroupMember("u-ivan", "Иван Сидоров", Editor),
        GroupMember("u-olga", "Ольга Кузнецова", Member),
      ],
    ),
    GroupSummary(
      id: "grp-study-1",
      title: "Учебный поток 2026",
      kind: TrainingGroup,
      archived: False,
      members: [
        GroupMember("u-anna", "Анна Петрова", GroupAdmin),
        GroupMember("u-dmitry", "Дмитрий Соколов", Student),
      ],
    ),
  ]
}

/// Форматирует бейдж профиля без противоречий и дублей:
/// - для гостя всегда строго "Гость" (без "Гость · Владелец");
/// - если имя совпадает с ролью (например, "Участник"), не дублирует ("Участник").
pub fn format_profile_badge(display_name: String, role: Role) -> String {
  let clean_name = string.trim(display_name)
  let role_ru = types.role_label_ru(role)
  case clean_name {
    "" | "Гость" -> "Гость"
    name if name == role_ru -> name
    name -> name <> " · " <> role_ru
  }
}

pub fn initial_model(channel: AuthChannel, bearer_input: String) -> Model {
  Model(
    active_tab: TabAuth,
    auth_mode: ModeLogin,
    channel: channel,
    user_display_name: "Гость",
    user_role: Viewer,
    login_input: "",
    display_name_input: "",
    password_input: "",
    invite_code_input: "",
    bearer_input: bearer_input,
    groups: default_groups(),
    selected_group_id: "grp-alpha",
    new_group_title: "",
    new_group_kind: ProjectGroup,
    manual_target_user: "u-ivan",
    manual_target_role: Editor,
    manual_reason: "Плановое обновление прав группы",
    ai_admin_prompt: "",
    pending_plan: None,
    s01_mode: S01Edit,
    s01_doc_id: "DOC-S01-2026-0042",
    s01_doc_type: "служебная_записка",
    s01_group_id: "grp-alpha",
    s01_title: "Служебная записка о порядке работы группы",
    s01_body: "Рабочий текст документа. Официальное подписание выполняется только человеком.",
    s01_status: Draft,
    s01_allow_ai_read: True,
    assistant_open: False,
    assistant_prompt: "",
    assistant_doc_scope: "DOC-S01-2026-0042",
    assistant_messages: [
      AssistantMessage(
        from_user: False,
        text: "Я личный ИИ-помощник. Отвечаю только по документам, к которым у вас есть доступ, и не ставлю электронную подпись.",
        is_warning: False,
      ),
    ],
    assistant_cards: [],
    last_audit_receipt: None,
    last_dlp_status: None,
    busy: False,
    status_notice: "Готово к работе. Выберите раздел или войдите в систему.",
    error_notice: "",
  )
}

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  let csrf = api.read_csrf_cookie()
  let bearer = api.read_bearer_token()
  let initial_channel = case csrf, bearer {
    "", "" -> Guest
    token, _ if token != "" -> CookieCsrf(token)
    _, b_token -> BearerAgent(b_token)
  }

  let model = initial_model(initial_channel, bearer)

  let boot_effect = case initial_channel {
    Guest -> effect.none()
    ch -> api.fetch_me(ch, AuthMeFinished)
  }

  #(model, boot_effect)
}

fn can_edit_s01(status: DocStatus) -> Bool {
  case status {
    Draft -> True
    InReview | Signed | Archived -> False
  }
}

fn parse_doc_scope(scope: String) -> List(String) {
  scope
  |> string.split(",")
  |> list.map(string.trim)
  |> list.filter(fn(item) { item != "" })
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    SelectTab(tab) -> #(
      Model(..model, active_tab: tab, error_notice: ""),
      effect.none(),
    )

    SelectAuthMode(mode) -> #(
      Model(..model, auth_mode: mode, error_notice: ""),
      effect.none(),
    )

    UpdateLogin(v) -> #(Model(..model, login_input: v), effect.none())
    UpdateDisplayName(v) -> #(
      Model(..model, display_name_input: v),
      effect.none(),
    )
    UpdatePassword(v) -> #(Model(..model, password_input: v), effect.none())
    UpdateInviteCode(v) -> #(
      Model(..model, invite_code_input: v),
      effect.none(),
    )
    UpdateBearer(v) -> #(Model(..model, bearer_input: v), effect.none())

    SwitchToCookieChannel -> #(
      Model(
        ..model,
        channel: CookieCsrf(api.read_csrf_cookie()),
        status_notice: "Выбран браузерный режим (Cookie + CSRF).",
        error_notice: "",
      ),
      effect.none(),
    )

    SwitchToBearerChannel -> #(
      Model(
        ..model,
        channel: BearerAgent(string.trim(model.bearer_input)),
        status_notice: "Выбран сервисный режим (Bearer-токен).",
        error_notice: "",
      ),
      effect.none(),
    )

    SubmitAuth -> {
      let login_val = string.trim(model.login_input)
      case model.auth_mode {
        ModeLogin ->
          case login_val == "" {
            True -> #(
              Model(..model, error_notice: "Укажите логин или почту для входа."),
              effect.none(),
            )
            False -> #(
              Model(..model, busy: True, error_notice: ""),
              api.login(
                model.channel,
                login_val,
                model.password_input,
                "",
                AuthActionFinished,
              ),
            )
          }

        ModeInvite ->
          case login_val == "" || string.trim(model.invite_code_input) == "" {
            True -> #(
              Model(
                ..model,
                error_notice: "Укажите логин и код приглашения для вступления.",
              ),
              effect.none(),
            )
            False -> #(
              Model(..model, busy: True, error_notice: ""),
              api.login(
                model.channel,
                login_val,
                model.password_input,
                string.trim(model.invite_code_input),
                AuthActionFinished,
              ),
            )
          }

        ModeRegister ->
          case login_val == "" || string.trim(model.display_name_input) == "" {
            True -> #(
              Model(
                ..model,
                error_notice: "Укажите логин и отображаемое имя для регистрации.",
              ),
              effect.none(),
            )
            False -> #(
              Model(..model, busy: True, error_notice: ""),
              api.register(
                model.channel,
                login_val,
                string.trim(model.display_name_input),
                model.password_input,
                AuthActionFinished,
              ),
            )
          }
      }
    }

    SubmitLogout -> #(
      Model(..model, busy: True, error_notice: ""),
      api.logout(model.channel, LogoutFinished),
    )

    AuthMeFinished(Ok(profile)) | AuthActionFinished(Ok(profile)) -> {
      let next_channel = case model.channel {
        BearerAgent(tok) -> BearerAgent(tok)
        _ ->
          case profile.csrf_token {
            "" -> CookieCsrf(api.read_csrf_cookie())
            csrf -> CookieCsrf(csrf)
          }
      }
      #(
        Model(
          ..model,
          busy: False,
          channel: next_channel,
          user_display_name: profile.display_name,
          user_role: profile.role,
          password_input: "",
          status_notice: "Вы вошли: "
            <> format_profile_badge(profile.display_name, profile.role)
            <> ".",
          error_notice: "",
        ),
        effect.none(),
      )
    }

    AuthMeFinished(Error(_)) -> #(
      Model(
        ..model,
        busy: False,
        status_notice: "Сессия не найдена. Выполните вход.",
      ),
      effect.none(),
    )

    AuthActionFinished(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    LogoutFinished(_) -> #(
      Model(
        ..model,
        busy: False,
        channel: Guest,
        user_display_name: "Гость",
        user_role: Viewer,
        pending_plan: None,
        status_notice: "Сеанс завершён.",
        error_notice: "",
      ),
      effect.none(),
    )

    SelectGroup(group_id) -> #(
      Model(..model, selected_group_id: group_id, s01_group_id: group_id),
      effect.none(),
    )

    UpdateNewGroupTitle(v) -> #(
      Model(..model, new_group_title: v),
      effect.none(),
    )
    UpdateNewGroupKind(k) -> #(Model(..model, new_group_kind: k), effect.none())
    UpdateManualTargetUser(v) -> #(
      Model(..model, manual_target_user: v),
      effect.none(),
    )
    UpdateManualTargetRole(r) -> #(
      Model(..model, manual_target_role: r),
      effect.none(),
    )
    UpdateManualReason(v) -> #(Model(..model, manual_reason: v), effect.none())

    RequestManualPreview(cmd) -> {
      let delegation_ok = case cmd {
        AddMemberCmd(_, _, role) -> roles.can_delegate(model.user_role, role)
        SetRoleCmd(_, _, new_role, _) ->
          roles.can_delegate(model.user_role, new_role)
        CreateGroupCmd(_, _) | RemoveMemberCmd(_, _, _) | ArchiveGroupCmd(_, _) ->
          True
      }
      case delegation_ok {
        False -> #(
          Model(
            ..model,
            error_notice: api.api_error_message_ru(ContractError(
              DelegationEscalationForbidden,
            )),
          ),
          effect.none(),
        )
        True -> #(
          Model(..model, busy: True, error_notice: ""),
          api.preview_commands(model.channel, [cmd], PreviewReady),
        )
      }
    }

    UpdateAiAdminPrompt(v) -> #(
      Model(..model, ai_admin_prompt: v),
      effect.none(),
    )

    RequestAiAdminPlan -> {
      let prompt = string.trim(model.ai_admin_prompt)
      case prompt == "" {
        True -> #(
          Model(
            ..model,
            error_notice: "Опишите, какие изменения нужно внести в группу.",
          ),
          effect.none(),
        )
        False -> {
          let fallback = [
            SetRoleCmd(
              group_id: model.selected_group_id,
              target_user_id: model.manual_target_user,
              new_role: model.manual_target_role,
              reason: prompt,
            ),
          ]
          #(
            Model(..model, busy: True, error_notice: ""),
            api.plan_ai_admin(model.channel, prompt, fallback, PreviewReady),
          )
        }
      }
    }

    PreviewReady(Ok(plan)) -> #(
      Model(
        ..model,
        busy: False,
        pending_plan: Some(plan),
        status_notice: "План изменений готов. Проверьте список действий и подтвердите выполнение.",
        error_notice: "",
      ),
      effect.none(),
    )

    PreviewReady(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    CancelPreview -> #(
      Model(
        ..model,
        pending_plan: None,
        status_notice: "Предпросмотр отменён. Изменения не применялись.",
      ),
      effect.none(),
    )

    ConfirmPreviewExecution ->
      case model.pending_plan {
        None -> #(
          Model(
            ..model,
            error_notice: api.api_error_message_ru(ContractError(
              PreviewTokenRequired,
            )),
          ),
          effect.none(),
        )
        Some(plan) ->
          case preview.is_valid_preview_diff(plan.diff) {
            False -> #(
              Model(
                ..model,
                error_notice: api.api_error_message_ru(ContractError(
                  PreviewTokenRequired,
                )),
              ),
              effect.none(),
            )
            True -> #(
              Model(..model, busy: True, error_notice: ""),
              api.execute_commands(model.channel, plan, CommandExecuted),
            )
          }
      }

    CommandExecuted(Ok(msg_text)) -> #(
      Model(
        ..model,
        busy: False,
        pending_plan: None,
        ai_admin_prompt: "",
        status_notice: msg_text,
        error_notice: "",
      ),
      effect.none(),
    )

    CommandExecuted(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    SelectS01Mode(mode) -> {
      let next_id = case mode {
        S01Create -> ""
        S01Edit ->
          case model.s01_doc_id {
            "" -> "DOC-S01-2026-0042"
            existing -> existing
          }
      }
      #(
        Model(..model, s01_mode: mode, s01_doc_id: next_id, error_notice: ""),
        effect.none(),
      )
    }

    UpdateS01DocId(v) -> #(Model(..model, s01_doc_id: v), effect.none())
    UpdateS01DocType(v) -> #(Model(..model, s01_doc_type: v), effect.none())
    UpdateS01GroupId(v) -> #(Model(..model, s01_group_id: v), effect.none())
    UpdateS01Title(v) -> #(Model(..model, s01_title: v), effect.none())
    UpdateS01Body(v) -> #(Model(..model, s01_body: v), effect.none())
    ToggleS01AiRead -> #(
      Model(..model, s01_allow_ai_read: !model.s01_allow_ai_read),
      effect.none(),
    )

    SaveS01Document ->
      case can_edit_s01(model.s01_status) {
        False -> #(
          Model(
            ..model,
            error_notice: "Редактирование недоступно для документа в статусе «"
              <> types.doc_status_ru(model.s01_status)
              <> "».",
          ),
          effect.none(),
        )
        True ->
          case string.trim(model.s01_title) == "" {
            True -> #(
              Model(..model, error_notice: "Укажите название документа."),
              effect.none(),
            )
            False -> #(
              Model(..model, busy: True, error_notice: ""),
              api.save_s01_document(
                model.channel,
                string.trim(model.s01_doc_id),
                model.s01_doc_type,
                model.s01_group_id,
                string.trim(model.s01_title),
                model.s01_body,
                model.s01_allow_ai_read,
                S01Saved,
              ),
            )
          }
      }

    ArchiveS01Document ->
      case string.trim(model.s01_doc_id) {
        "" -> #(
          Model(
            ..model,
            error_notice: "Сначала сохраните документ, чтобы перенести его в архив.",
          ),
          effect.none(),
        )
        doc_id -> #(
          Model(..model, busy: True, error_notice: ""),
          api.archive_s01_document(model.channel, doc_id, S01Archived),
        )
      }

    RestoreS01Document ->
      case string.trim(model.s01_doc_id) {
        "" -> #(model, effect.none())
        doc_id -> #(
          Model(..model, busy: True, error_notice: ""),
          api.restore_s01_document(model.channel, doc_id, S01Restored),
        )
      }

    S01Saved(Ok(msg_text)) -> #(
      Model(..model, busy: False, status_notice: msg_text, error_notice: ""),
      effect.none(),
    )
    S01Saved(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    S01Archived(Ok(msg_text)) -> #(
      Model(
        ..model,
        busy: False,
        s01_status: Archived,
        status_notice: msg_text
          <> " (документ перенесён в архив, физическое удаление запрещено).",
        error_notice: "",
      ),
      effect.none(),
    )
    S01Archived(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    S01Restored(Ok(msg_text)) -> #(
      Model(
        ..model,
        busy: False,
        s01_status: Draft,
        status_notice: msg_text
          <> " (документ восстановлен из архива в черновик).",
        error_notice: "",
      ),
      effect.none(),
    )
    S01Restored(Error(err)) -> #(
      Model(..model, busy: False, error_notice: api.api_error_message_ru(err)),
      effect.none(),
    )

    ToggleAssistant -> #(
      Model(..model, assistant_open: !model.assistant_open),
      effect.none(),
    )

    UpdateAssistantPrompt(v) -> #(
      Model(..model, assistant_prompt: v),
      effect.none(),
    )

    UpdateAssistantDocScope(v) -> #(
      Model(..model, assistant_doc_scope: v),
      effect.none(),
    )

    AskPersonalAssistant -> {
      let q = string.trim(model.assistant_prompt)
      case q == "" {
        True -> #(model, effect.none())
        False ->
          case types.is_esignature_request(q) {
            True -> {
              let refusal =
                api.api_error_message_ru(ContractError(AiEsignatureForbidden))
              let next_msgs =
                list.append(model.assistant_messages, [
                  AssistantMessage(from_user: True, text: q, is_warning: False),
                  AssistantMessage(
                    from_user: False,
                    text: refusal,
                    is_warning: True,
                  ),
                ])
              #(
                Model(
                  ..model,
                  assistant_prompt: "",
                  assistant_messages: next_msgs,
                ),
                effect.none(),
              )
            }
            False -> {
              let next_msgs =
                list.append(model.assistant_messages, [
                  AssistantMessage(from_user: True, text: q, is_warning: False),
                ])
              #(
                Model(
                  ..model,
                  busy: True,
                  assistant_prompt: "",
                  assistant_messages: next_msgs,
                ),
                api.ask_assistant(
                  model.channel,
                  q,
                  parse_doc_scope(model.assistant_doc_scope),
                  AssistantReplied,
                ),
              )
            }
          }
      }
    }

    AssistantReplied(Ok(reply)) -> {
      let badge = case reply.meta.pii_tokenized {
        True ->
          case reply.meta.redacted_count > 0 {
            True ->
              " [152-ФЗ: защита ПДн активна, обезличено: "
              <> int.to_string(reply.meta.redacted_count)
              <> "]"
            False -> " [152-ФЗ: защита ПДн активна]"
          }
        False -> ""
      }
      let next_msgs =
        list.append(model.assistant_messages, [
          AssistantMessage(
            from_user: False,
            text: reply.answer <> badge,
            is_warning: False,
          ),
        ])
      let next_receipt = case reply.receipt {
        Some(r) -> Some(r)
        None -> model.last_audit_receipt
      }
      #(
        Model(
          ..model,
          busy: False,
          assistant_messages: next_msgs,
          last_audit_receipt: next_receipt,
        ),
        effect.none(),
      )
    }

    AssistantReplied(Error(err)) -> {
      let next_msgs =
        list.append(model.assistant_messages, [
          AssistantMessage(
            from_user: False,
            text: api.api_error_message_ru(err),
            is_warning: True,
          ),
        ])
      #(
        Model(..model, busy: False, assistant_messages: next_msgs),
        effect.none(),
      )
    }

    RecordAuditReceipt(receipt) -> #(
      Model(..model, last_audit_receipt: Some(receipt)),
      effect.none(),
    )

    RecordDlpStatus(status) -> #(
      Model(..model, last_dlp_status: Some(status)),
      effect.none(),
    )

    AddActionCard(card) -> #(
      Model(
        ..model,
        assistant_open: True,
        assistant_cards: list.append(model.assistant_cards, [card]),
      ),
      effect.none(),
    )

    DismissActionCard(target_id) -> #(
      Model(
        ..model,
        assistant_cards: list.filter(model.assistant_cards, fn(c) {
          action_cards.card_id(c) != target_id
        }),
      ),
      effect.none(),
    )

    ApplyActionCardS01Draft(doc_id, title, summary, allow_ai) -> #(
      Model(
        ..model,
        active_tab: TabS01,
        s01_doc_id: doc_id,
        s01_title: title,
        s01_body: summary,
        s01_allow_ai_read: allow_ai,
        s01_status: Draft,
        status_notice: "Черновик из карточки помощника открыт в редакторе S-01. Подписывает только человек.",
        error_notice: "",
      ),
      effect.none(),
    )

    OpenS16FromCard(doc_id) -> #(
      Model(
        ..model,
        active_tab: TabS16,
        s01_doc_id: doc_id,
        status_notice: "Открыта схема процесса S-16 для документа " <> doc_id <> ".",
        error_notice: "",
      ),
      effect.none(),
    )
  }
}

fn channel_label(channel: AuthChannel) -> String {
  case channel {
    Guest -> "Гость (без активного сеанса)"
    CookieCsrf(_) -> "Cookie + CSRF (браузер)"
    BearerAgent(_) -> "Bearer (сервисный агент)"
  }
}

fn view_auditor_receipt_and_dlp(model: Model) -> Element(Msg) {
  let receipt_node = case model.last_audit_receipt {
    None -> element.none()
    Some(r) ->
      case audit.is_valid_receipt(r) {
        True ->
          html.p([attribute.attribute("data-merkle-receipt", "valid")], [
            html.text(
              "Квитанция журнала подтверждена: #"
              <> int.to_string(r.leaf_index)
              <> " из "
              <> int.to_string(r.log_size)
              <> " ("
              <> types.audit_event_label_ru(r.event_kind)
              <> "), корень: "
              <> string.slice(r.root_hash_hex, 0, 12)
              <> "…",
            ),
          ])
        False ->
          html.p([attribute.attribute("data-merkle-receipt", "invalid")], [
            html.text(
              "Квитанция журнала не прошла проверку целостности (ожидается обновление от сервера).",
            ),
          ])
      }
  }

  let dlp_node = case model.last_dlp_status {
    None -> element.none()
    Some(s) ->
      case audit.is_safe_for_llm(s) {
        True ->
          html.p([attribute.attribute("data-dlp-gate", "safe")], [
            html.text(
              "Серверный DLP 152-ФЗ: безопасно для ИИ (обезличено: "
              <> int.to_string(s.redacted_count)
              <> ", открытых ПДн: 0).",
            ),
          ])
        False ->
          html.p([attribute.attribute("data-dlp-gate", "blocked")], [
            html.text(
              "Серверный DLP 152-ФЗ: отправка во внешний ИИ заблокирована (обнаружены необезличенные ПДн).",
            ),
          ])
      }
  }

  html.div([], [receipt_node, dlp_node])
}

fn tab_button(current: Tab, target: Tab, label: String) -> Element(Msg) {
  let active = current == target
  html.button(
    [
      attribute.type_("button"),
      attribute.attribute("aria-pressed", case active {
        True -> "true"
        False -> "false"
      }),
      event.on_click(SelectTab(target)),
    ],
    [html.text(label)],
  )
}

fn view_auth_tab(model: Model) -> Element(Msg) {
  let submit_label = case model.auth_mode {
    ModeLogin -> "Войти"
    ModeRegister -> "Зарегистрироваться"
    ModeInvite -> "Принять приглашение"
  }
  html.section([attribute.attribute("data-screen", "auth")], [
    html.h2([], [html.text("Вход и доступ")]),
    html.p([], [
      html.text(
        "Текущий профиль: "
        <> format_profile_badge(model.user_display_name, model.user_role),
      ),
    ]),
    html.div([attribute.attribute("role", "group"), attribute.attribute("aria-label", "Режим входа")], [
      html.button(
        [attribute.type_("button"), event.on_click(SelectAuthMode(ModeLogin))],
        [html.text("Вход")],
      ),
      html.button(
        [
          attribute.type_("button"),
          event.on_click(SelectAuthMode(ModeRegister)),
        ],
        [html.text("Регистрация")],
      ),
      html.button(
        [attribute.type_("button"), event.on_click(SelectAuthMode(ModeInvite))],
        [html.text("По приглашению")],
      ),
    ]),
    html.div([], [
      html.label([], [
        html.text("Логин или почта"),
        html.input([
          attribute.type_("text"),
          attribute.value(model.login_input),
          event.on_input(UpdateLogin),
        ]),
      ]),
      case model.auth_mode {
        ModeRegister ->
          html.label([], [
            html.text("Отображаемое имя"),
            html.input([
              attribute.type_("text"),
              attribute.value(model.display_name_input),
              event.on_input(UpdateDisplayName),
            ]),
          ])
        _ -> element.none()
      },
      html.label([], [
        html.text("Пароль"),
        html.input([
          attribute.type_("password"),
          attribute.value(model.password_input),
          event.on_input(UpdatePassword),
        ]),
      ]),
      case model.auth_mode {
        ModeInvite ->
          html.label([], [
            html.text("Код приглашения"),
            html.input([
              attribute.type_("text"),
              attribute.value(model.invite_code_input),
              event.on_input(UpdateInviteCode),
            ]),
          ])
        _ -> element.none()
      },
    ]),
    html.div([], [
      html.button(
        [
          attribute.type_("button"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy),
          event.on_click(SubmitAuth),
        ],
        [html.text(submit_label)],
      ),
      html.button(
        [
          attribute.type_("button"),
          attribute.disabled(model.busy),
          event.on_click(SubmitLogout),
        ],
        [html.text("Выйти")],
      ),
    ]),
    html.details([attribute.attribute("data-auditor-details", "1")], [
      html.summary([], [html.text("Для проверяющего")]),
      html.p([], [
        html.text("Активный канал: " <> channel_label(model.channel)),
      ]),
      html.p([], [
        html.text(
          "Изоляция каналов соблюдена: Cookie+CSRF и Bearer не отправляются одновременно.",
        ),
      ]),
      html.div([], [
        html.button(
          [attribute.type_("button"), event.on_click(SwitchToCookieChannel)],
          [html.text("Режим браузера (Cookie)")],
        ),
        html.input([
          attribute.type_("password"),
          attribute.placeholder("Bearer-токен агента"),
          attribute.value(model.bearer_input),
          event.on_input(UpdateBearer),
        ]),
        html.button(
          [attribute.type_("button"), event.on_click(SwitchToBearerChannel)],
          [html.text("Режим агента (Bearer)")],
        ),
      ]),
    ]),
  ])
}

fn view_group_card(selected_id: String, group: GroupSummary) -> Element(Msg) {
  let is_selected = group.id == selected_id
  html.li([], [
    html.button(
      [
        attribute.type_("button"),
        attribute.attribute("aria-pressed", case is_selected {
          True -> "true"
          False -> "false"
        }),
        event.on_click(SelectGroup(group.id)),
      ],
      [
        html.text(
          group.title
          <> " — "
          <> types.group_kind_label_ru(group.kind)
          <> " ("
          <> int.to_string(list.length(group.members))
          <> " уч.)",
        ),
      ],
    ),
  ])
}

fn view_member_row(member: GroupMember) -> Element(Msg) {
  html.li([], [
    html.text(
      member.display_name
      <> " ("
      <> member.user_id
      <> ") — "
      <> types.role_label_ru(member.role),
    ),
  ])
}

fn view_groups_tab(model: Model) -> Element(Msg) {
  let selected_members =
    model.groups
    |> list.find(fn(g) { g.id == model.selected_group_id })
    |> fn(res) {
      case res {
        Ok(g) -> g.members
        Error(_) -> []
      }
    }

  let create_cmd =
    CreateGroupCmd(
      title: case string.trim(model.new_group_title) {
        "" -> "Новая рабочая группа"
        t -> t
      },
      kind: model.new_group_kind,
    )
  let add_cmd =
    AddMemberCmd(
      group_id: model.selected_group_id,
      target_user_id: model.manual_target_user,
      role: model.manual_target_role,
    )
  let set_role_cmd =
    SetRoleCmd(
      group_id: model.selected_group_id,
      target_user_id: model.manual_target_user,
      new_role: model.manual_target_role,
      reason: model.manual_reason,
    )
  let remove_cmd =
    RemoveMemberCmd(
      group_id: model.selected_group_id,
      target_user_id: model.manual_target_user,
      reason: model.manual_reason,
    )
  let archive_cmd =
    ArchiveGroupCmd(
      group_id: model.selected_group_id,
      reason: model.manual_reason,
    )

  html.section([attribute.attribute("data-screen", "groups")], [
    html.h2([], [html.text("Группы и ИИ-админ")]),
    html.ul(
      [],
      list.map(model.groups, fn(g) {
        view_group_card(model.selected_group_id, g)
      }),
    ),
    html.h3([], [html.text("Участники выбранной группы")]),
    html.ul([], list.map(selected_members, view_member_row)),
    html.h3([], [html.text("ИИ-администратор группы (по тексту)")]),
    html.p([], [
      html.text(
        "Опишите задачу простыми словами. Любое важное изменение сначала покажет план и потребует вашего подтверждения.",
      ),
    ]),
    html.textarea(
      [
        attribute.placeholder(
          "Например: назначь участника u-ivan редактором в группе grp-alpha",
        ),
        event.on_input(UpdateAiAdminPrompt) |> event.debounce(150),
      ],
      model.ai_admin_prompt,
    ),
    html.div([], [
      html.button(
        [
          attribute.type_("button"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy),
          event.on_click(RequestAiAdminPlan),
        ],
        [html.text("Сформировать план действий")],
      ),
    ]),
    html.h3([], [html.text("Ручное управление группой")]),
    html.div([], [
      html.input([
        attribute.type_("text"),
        attribute.placeholder("Название новой группы"),
        attribute.value(model.new_group_title),
        event.on_input(UpdateNewGroupTitle),
      ]),
      html.button(
        [
          attribute.type_("button"),
          event.on_click(UpdateNewGroupKind(ProjectGroup)),
        ],
        [html.text("Проектная")],
      ),
      html.button(
        [
          attribute.type_("button"),
          event.on_click(UpdateNewGroupKind(TrainingGroup)),
        ],
        [html.text("Учебная")],
      ),
      html.button(
        [
          attribute.type_("button"),
          event.on_click(RequestManualPreview(create_cmd)),
        ],
        [html.text("Создать группу")],
      ),
    ]),
    html.div([], [
      html.input([
        attribute.type_("text"),
        attribute.placeholder("Идентификатор участника"),
        attribute.value(model.manual_target_user),
        event.on_input(UpdateManualTargetUser),
      ]),
      html.input([
        attribute.type_("text"),
        attribute.placeholder("Причина изменения"),
        attribute.value(model.manual_reason),
        event.on_input(UpdateManualReason),
      ]),
      html.div([], [
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(Viewer)),
          ],
          [html.text("Наблюдатель")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(Student)),
          ],
          [html.text("Ученик")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(Member)),
          ],
          [html.text("Участник")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(Editor)),
          ],
          [html.text("Редактор")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(GroupAdmin)),
          ],
          [html.text("Администратор")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(UpdateManualTargetRole(Owner)),
          ],
          [html.text("Владелец")],
        ),
      ]),
      html.div([], [
        html.button(
          [
            attribute.type_("button"),
            event.on_click(RequestManualPreview(add_cmd)),
          ],
          [html.text("Добавить участника")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(RequestManualPreview(set_role_cmd)),
          ],
          [html.text("Сменить роль")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(RequestManualPreview(remove_cmd)),
          ],
          [html.text("Исключить")],
        ),
        html.button(
          [
            attribute.type_("button"),
            event.on_click(RequestManualPreview(archive_cmd)),
          ],
          [html.text("В архив")],
        ),
      ]),
    ]),
    case model.pending_plan {
      None -> element.none()
      Some(plan) ->
        html.div([attribute.attribute("data-preview-diff", "1")], [
          html.h3([], [
            html.text("Предпросмотр изменений (требуется подтверждение)"),
          ]),
          html.p([], [html.text("Причина: " <> plan.diff.reason)]),
          html.ul(
            [],
            list.map(plan.commands, fn(cmd) {
              let flag = case types.requires_preview_and_confirmation(cmd) {
                True -> " [критическое действие]"
                False -> ""
              }
              html.li([], [html.text(types.command_summary_ru(cmd) <> flag)])
            }),
          ),
          html.button(
            [
              attribute.type_("button"),
              attribute.attribute("data-primary-action", "1"),
              attribute.disabled(model.busy),
              event.on_click(ConfirmPreviewExecution),
            ],
            [html.text("Подтвердить и выполнить")],
          ),
          html.button(
            [attribute.type_("button"), event.on_click(CancelPreview)],
            [html.text("Отменить")],
          ),
          html.details([attribute.attribute("data-auditor-details", "1")], [
            html.summary([], [html.text("Для проверяющего")]),
            html.p([], [
              html.text("Токен предпросмотра: " <> plan.diff.preview_diff_token),
            ]),
            html.p([], [
              html.text(
                "Контрольная сумма плана: " <> plan.diff.preview_diff_sha256,
              ),
            ]),
          ]),
        ])
    },
  ])
}

fn view_s01_tab(model: Model) -> Element(Msg) {
  let pii_hints =
    types.detect_pii_ux_hints(model.s01_title <> " " <> model.s01_body)
  let editable = can_edit_s01(model.s01_status)

  html.section([attribute.attribute("data-screen", "s01")], [
    html.h2([], [html.text("Редактор документа S-01")]),
    html.p([], [
      html.text("Статус документа (только для чтения): "),
      html.strong([], [html.text(types.doc_status_ru(model.s01_status))]),
    ]),
    html.div([], [
      html.button(
        [attribute.type_("button"), event.on_click(SelectS01Mode(S01Edit))],
        [html.text("Редактировать")],
      ),
      html.button(
        [attribute.type_("button"), event.on_click(SelectS01Mode(S01Create))],
        [html.text("Создать новый")],
      ),
    ]),
    html.label([], [
      html.text("Номер документа"),
      html.input([
        attribute.type_("text"),
        attribute.value(model.s01_doc_id),
        attribute.disabled(model.s01_mode == S01Create),
        event.on_input(UpdateS01DocId),
      ]),
    ]),
    html.label([], [
      html.text("Вид документа"),
      html.input([
        attribute.type_("text"),
        attribute.value(model.s01_doc_type),
        event.on_input(UpdateS01DocType),
      ]),
    ]),
    html.label([], [
      html.text("Группа документа"),
      html.input([
        attribute.type_("text"),
        attribute.value(model.s01_group_id),
        event.on_input(UpdateS01GroupId),
      ]),
    ]),
    html.label([], [
      html.text("Заголовок документа"),
      html.input([
        attribute.type_("text"),
        attribute.value(model.s01_title),
        attribute.disabled(!editable),
        event.on_input(UpdateS01Title),
      ]),
    ]),
    html.label([], [
      html.text("Текст документа"),
      html.textarea(
        [attribute.disabled(!editable), event.on_input(UpdateS01Body)],
        model.s01_body,
      ),
    ]),
    case list.is_empty(pii_hints) {
      True -> element.none()
      False ->
        html.p([attribute.attribute("role", "alert")], [
          html.text(
            "Подсказка 152-ФЗ: в тексте замечены возможные персональные данные ("
            <> string.join(pii_hints, ", ")
            <> "). Перед передачей во внешний ИИ сервер обезличит их автоматически.",
          ),
        ])
    },
    html.label([], [
      html.input([
        attribute.type_("checkbox"),
        attribute.checked(model.s01_allow_ai_read),
        event.on_click(ToggleS01AiRead),
      ]),
      html.text("Разрешить чтение личным ИИ-ассистентом (152-ФЗ)"),
    ]),
    html.div([], [
      html.button(
        [
          attribute.type_("button"),
          attribute.attribute("data-primary-action", "1"),
          attribute.disabled(model.busy || !editable),
          event.on_click(SaveS01Document),
        ],
        [html.text("Сохранить документ")],
      ),
      case model.s01_status {
        Archived ->
          html.button(
            [
              attribute.type_("button"),
              attribute.attribute("data-primary-action", "1"),
              attribute.disabled(model.busy),
              event.on_click(RestoreS01Document),
            ],
            [html.text("Восстановить из архива")],
          )
        _ ->
          html.button(
            [
              attribute.type_("button"),
              attribute.attribute("data-primary-action", "1"),
              attribute.disabled(model.busy),
              event.on_click(ArchiveS01Document),
            ],
            [html.text("Перенести в архив")],
          )
      },
    ]),
    html.p([], [
      html.text(
        "Официальная электронная подпись (63-ФЗ / МЧД 003) выполняется только человеком; ИИ-помощник не может подписать документ.",
      ),
    ]),
    html.details([attribute.attribute("data-auditor-details", "1")], [
      html.summary([], [html.text("Для проверяющего")]),
      html.p([], [
        html.text(
          "Архивация использует POST /api/s01/documents/:doc_id/archive, восстановление — POST /api/s01/documents/:doc_id/restore. Физическое удаление запрещено.",
        ),
      ]),
      view_auditor_receipt_and_dlp(model),
    ]),
  ])
}

fn view_assistant_widget(model: Model) -> Element(Msg) {
  let pii_hints = types.detect_pii_ux_hints(model.assistant_prompt)
  html.aside([attribute.attribute("data-widget", "personal-ai-assistant")], [
    html.button(
      [attribute.type_("button"), event.on_click(ToggleAssistant)],
      [
        html.text(case model.assistant_open {
          True -> "Свернуть личного ИИ-помощника"
          False -> "Личный ИИ-помощник"
        }),
      ],
    ),
    case model.assistant_open {
      False -> element.none()
      True ->
        html.div([], [
          html.label([], [
            html.text("Документы для контекста (через запятую)"),
            html.input([
              attribute.type_("text"),
              attribute.value(model.assistant_doc_scope),
              event.on_input(UpdateAssistantDocScope),
            ]),
          ]),
          keyed.ul(
            [],
            list.index_map(model.assistant_messages, fn(item, idx) {
              let prefix = case item.from_user {
                True -> "Вы: "
                False -> "Помощник: "
              }
              #(
                "msg-" <> int.to_string(idx),
                html.li(
                  [
                    attribute.attribute("data-warning", case item.is_warning {
                      True -> "1"
                      False -> "0"
                    }),
                  ],
                  [html.text(prefix <> item.text)],
                ),
              )
            }),
          ),
          case list.is_empty(model.assistant_cards) {
            True -> element.none()
            False ->
              keyed.div(
                [attribute.attribute("data-action-cards", "1")],
                list.map(model.assistant_cards, fn(card) {
                  #(
                    action_cards.card_id(card),
                    action_cards.view_card(
                      card,
                      on_open_s01_draft: ApplyActionCardS01Draft,
                      on_open_groups: SelectTab(TabGroups),
                      on_open_s16: OpenS16FromCard,
                      on_dismiss: DismissActionCard,
                    ),
                  )
                }),
              )
          },
          case list.is_empty(pii_hints) {
            True -> element.none()
            False ->
              html.p([], [
                html.text(
                  "152-ФЗ: в вопросе замечены "
                  <> string.join(pii_hints, ", ")
                  <> " — сервер защитит их до отправки в модель.",
                ),
              ])
          },
          html.input([
            attribute.type_("text"),
            attribute.placeholder("Задайте вопрос по доступным документам"),
            attribute.value(model.assistant_prompt),
            event.on_input(UpdateAssistantPrompt) |> event.debounce(150),
          ]),
          html.button(
            [
              attribute.type_("button"),
              attribute.attribute("data-primary-action", "1"),
              attribute.disabled(model.busy),
              event.on_click(AskPersonalAssistant),
            ],
            [html.text("Спросить")],
          ),
        ])
    },
  ])
}

pub fn view(model: Model) -> Element(Msg) {
  html.div([attribute.attribute("data-app", "uklad-lustre")], [
    html.header([attribute.class("fd-app-header")], [
      html.div([attribute.class("fd-app-header-inner")], [
        html.div([attribute.class("fd-brand")], [
          html.h1([attribute.class("fd-brand-title")], [
            html.text("УКЛАД · Рабочее пространство"),
          ]),
          html.span(
            [
              attribute.class("fd-badge"),
              attribute.attribute("data-profile-badge", "1"),
            ],
            [html.text(format_profile_badge(model.user_display_name, model.user_role))],
          ),
        ]),
      ]),
      html.nav(
        [
          attribute.class("fd-nav-tabs"),
          attribute.attribute("role", "tablist"),
          attribute.attribute("aria-label", "Разделы рабочего пространства"),
        ],
        [
        tab_button(model.active_tab, TabAuth, "Вход и доступ"),
        tab_button(model.active_tab, TabGroups, "Группы и ИИ-админ"),
        tab_button(model.active_tab, TabS01, "Редактор S-01"),
        tab_button(model.active_tab, TabMessages, "Сообщения"),
          tab_button(model.active_tab, TabS16, "Схема процесса"),
        ],
      ),
    ]),
    case model.error_notice {
      "" -> element.none()
      err -> html.p([attribute.attribute("role", "alert")], [html.text(err)])
    },
    case model.status_notice {
      "" -> element.none()
      msg -> html.p([attribute.attribute("role", "status")], [html.text(msg)])
    },
    html.main([], [
      case model.active_tab {
        TabAuth -> view_auth_tab(model)
        TabGroups -> view_groups_tab(model)
        TabS01 -> view_s01_tab(model)
        TabMessages ->
          html.section([], [
            html.h2([], [html.text("Сообщения и задачи")]),
            html.p([], [
              html.text("Раздел подключится к живым потокам на следующем шаге."),
            ]),
          ])
        TabS16 ->
          html.section([], [
            html.h2([], [html.text("Схема процесса")]),
            html.p([], [
              html.text(
                "Полная интерактивная карта процесса запланирована на Этап 2.",
              ),
            ]),
          ])
      },
    ]),
    view_assistant_widget(model),
  ])
}

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#fd-lustre-root", Nil)
  Nil
}
