//// УКЛАД (FrontierDoc) — UI-типы фронтенда поверх единого пакета frontierdoc_shared_contracts (Волна 2.3 / v3).
//// Все доменные типы (Role, DocStatus, GroupKind, GroupCommandKind, PreviewDiff, AuditEventKind, ApiErrorCode)
//// импортируются напрямую из packages/shared_contracts/ без локальных дублей (ADR-012).

import frontierdoc_shared_contracts/audit.{
  type AuditEventKind, AiAdminExecuted, AssistantQueryAudited, DocumentArchived,
  DocumentRestored, GroupArchived, MemberAdded, MemberRemoved, RoleChanged,
}
import frontierdoc_shared_contracts/commands.{type GroupCommandKind}
import frontierdoc_shared_contracts/documents.{
  type DocStatus, Archived, Draft, InReview, Signed,
}
import frontierdoc_shared_contracts/groups.{
  type GroupKind, ProjectGroup, TrainingGroup,
}
import frontierdoc_shared_contracts/preview.{type PreviewDiff}
import frontierdoc_shared_contracts/roles.{
  type Role, Editor, GroupAdmin, Member, Owner, Student, Viewer,
}
import gleam/list
import gleam/result
import gleam/string

/// Разбор роли из JSON-ответа сервера с каноническим roles.from_wire_role.
pub fn parse_role_wire(wire: String) -> Role {
  roles.from_wire_role(wire) |> result.unwrap(Viewer)
}

/// Разбор статуса документа S-01 из JSON-ответа сервера.
pub fn parse_doc_status_wire(wire: String) -> DocStatus {
  case string.lowercase(string.trim(wire)) {
    "in_review" | "in_approval" -> InReview
    "signed" | "registered" -> Signed
    "archived" -> Archived
    _ -> Draft
  }
}

/// Человекопонятная подпись роли на русском (без технического жаргона).
pub fn role_label_ru(role: Role) -> String {
  case role {
    Viewer -> "Наблюдатель"
    Student -> "Ученик"
    Member -> "Участник"
    Editor -> "Редактор"
    GroupAdmin -> "Администратор группы"
    Owner -> "Владелец"
  }
}

/// Человекопонятная подпись статуса документа S-01 (только для чтения в UI).
pub fn doc_status_ru(status: DocStatus) -> String {
  case status {
    Draft -> "Черновик"
    InReview -> "На согласовании"
    Signed -> "Подписан"
    Archived -> "В архиве"
  }
}

/// Человекопонятная подпись типа рабочей группы (единый GroupKind из shared_contracts/groups).
pub fn group_kind_label_ru(kind: GroupKind) -> String {
  case kind {
    ProjectGroup -> "Проектная группа"
    TrainingGroup -> "Учебная группа"
  }
}

/// Человекопонятная подпись события аудита в квитанции Merkle-журнала.
pub fn audit_event_label_ru(kind: AuditEventKind) -> String {
  case kind {
    DocumentArchived -> "Документ перенесён в архив"
    DocumentRestored -> "Документ восстановлен из архива"
    RoleChanged -> "Изменена роль участника"
    MemberAdded -> "Добавлен участник группы"
    MemberRemoved -> "Исключён участник группы"
    GroupArchived -> "Группа перенесена в архив"
    AiAdminExecuted -> "Выполнен план ИИ-администратора"
    AssistantQueryAudited -> "Проверен запрос к ИИ-помощнику"
  }
}

/// Жёсткое разделение каналов аутентификации (§2.4):
/// одновременная отправка Cookie+CSRF и Bearer невозможна на уровне типа.
pub type AuthChannel {
  Guest
  CookieCsrf(csrf_token: String)
  BearerAgent(token: String)
}

/// Режим экрана входа и доступа (полный паритет с cms_auth_panel.js).
pub type AuthMode {
  ModeLogin
  ModeRegister
  ModeInvite
}

/// Участник группы для отображения в панели управления.
pub type GroupMember {
  GroupMember(user_id: String, display_name: String, role: Role)
}

/// Карточка группы для списка на вкладке «Группы и ИИ-админ».
pub type GroupSummary {
  GroupSummary(
    id: String,
    title: String,
    kind: GroupKind,
    archived: Bool,
    members: List(GroupMember),
  )
}

/// Входящее сообщение для живой вкладки TabMessages (/api/messages/inbox).
pub type InboxMessage {
  InboxMessage(
    id: String,
    sender: String,
    recipient: String,
    subject: String,
    body: String,
    created_at: String,
  )
}

/// Загруженный с сервера документ S-01 (GET /api/s01/documents/:doc_id).
pub type S01LoadedDoc {
  S01LoadedDoc(
    doc_id: String,
    title: String,
    body: String,
    doc_type: String,
    group_id: String,
    status: DocStatus,
    allow_ai_read: Bool,
  )
}

/// Типизированная команда с параметрами, опирающаяся на канонический GroupCommandKind.
/// Запрещённые команды (delete_group, ai_sign_document, force_document_status)
/// физически непредставимы в этом типе.
pub type CmsCommand {
  CreateGroupCmd(title: String, kind: GroupKind)
  AddMemberCmd(group_id: String, target_user_id: String, role: Role)
  RemoveMemberCmd(group_id: String, target_user_id: String, reason: String)
  SetRoleCmd(
    group_id: String,
    target_user_id: String,
    new_role: Role,
    reason: String,
  )
  ArchiveGroupCmd(group_id: String, reason: String)
}

pub fn command_kind(cmd: CmsCommand) -> GroupCommandKind {
  case cmd {
    CreateGroupCmd(_, _) -> commands.CreateGroup
    AddMemberCmd(_, _, _) -> commands.AddMember
    RemoveMemberCmd(_, _, _) -> commands.RemoveMember
    SetRoleCmd(_, _, _, _) -> commands.SetRole
    ArchiveGroupCmd(_, _) -> commands.ArchiveGroup
  }
}

/// Критические команды требуют серверный preview_diff_token и подтверждение человека.
/// Логика берётся напрямую из frontierdoc_shared_contracts/commands.
pub fn requires_preview_and_confirmation(cmd: CmsCommand) -> Bool {
  commands.is_critical_command(command_kind(cmd))
}

/// Человекопонятное описание команды в блоке Preview Diff.
pub fn command_summary_ru(cmd: CmsCommand) -> String {
  case cmd {
    CreateGroupCmd(title, kind) ->
      "Создать группу «" <> title <> "» (" <> group_kind_label_ru(kind) <> ")"
    AddMemberCmd(group_id, user_id, role) ->
      "Добавить участника "
      <> user_id
      <> " в "
      <> group_id
      <> " с ролью «"
      <> role_label_ru(role)
      <> "»"
    RemoveMemberCmd(group_id, user_id, _) ->
      "Исключить участника " <> user_id <> " из группы " <> group_id
    SetRoleCmd(group_id, user_id, new_role, _) ->
      "Изменить роль "
      <> user_id
      <> " в "
      <> group_id
      <> " на «"
      <> role_label_ru(new_role)
      <> "»"
    ArchiveGroupCmd(group_id, _) ->
      "Перенести группу " <> group_id <> " в архив (без физического удаления)"
  }
}

/// Серверный план изменений, объединяющий общий PreviewDiff и список команд UI.
pub type PendingPlan {
  PendingPlan(diff: PreviewDiff, commands: List(CmsCommand))
}

/// Режим редактора документа S-01 (паритет с s01_document_editor_panel.js).
pub type S01Mode {
  S01Edit
  S01Create
}

/// Вкладки рабочего пространства /app (ADR-003+).
pub type Tab {
  TabAuth
  TabGroups
  TabS01
  TabMessages
  TabS16
}

/// Сообщение в компактном виджете личного ИИ-ассистента.
pub type AssistantMessage {
  AssistantMessage(from_user: Bool, text: String, is_warning: Bool)
}

/// Клиентская UX-подсказка по 152-ФЗ (не заменяет обязательный серверный DLP/токенизатор).
pub fn detect_pii_ux_hints(text: String) -> List(String) {
  let lower = string.lowercase(text)
  let checks = [
    #(
      string.contains(lower, "@") && string.contains(lower, "."),
      "электронная почта",
    ),
    #(
      string.contains(lower, "+7")
        || string.contains(lower, "8-9")
        || string.contains(lower, "89"),
      "телефон",
    ),
    #(
      string.contains(lower, "снилс") || string.contains(lower, "snils"),
      "СНИЛС",
    ),
    #(
      string.contains(lower, "инн") || string.contains(lower, "паспорт"),
      "ИНН / паспорт",
    ),
  ]
  checks
  |> list.filter(fn(item) { item.0 })
  |> list.map(fn(item) { item.1 })
}

/// Клиентская UX-проверка попытки попросить ИИ подписать документ за человека (63-ФЗ / МЧД 003).
pub fn is_esignature_request(prompt: String) -> Bool {
  let lower = string.lowercase(prompt)
  string.contains(lower, "подпиши")
  || string.contains(lower, "подписать")
  || string.contains(lower, "поставь подпись")
  || string.contains(lower, "подпись за меня")
  || string.contains(lower, "sign document")
}
