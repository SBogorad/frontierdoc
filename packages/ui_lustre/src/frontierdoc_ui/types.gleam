//// УКЛАД (FrontierDoc) — Общие доменные типы фронтенда (Gleam + Lustre)
//// Выровнено 1-в-1 с contracts/cms_group_command_api_v1.json (v1.1.0),
//// contracts/personal_ai_assistant_acl_invariants_v1.json (v1.1.0) и ADR-012.

/// Роли RBAC (единая шкала рангов 1..5 с контрактом Лапласа r2).
pub type Role {
  Viewer
  Student
  Member
  Editor
  GroupAdmin
  Owner
}

/// Возвращает канонический числовой ранг роли (1..5).
pub fn role_rank(role: Role) -> Int {
  case role {
    Viewer -> 1
    Student -> 2
    Member -> 2
    Editor -> 3
    GroupAdmin -> 4
    Owner -> 5
  }
}

/// Канонический строковый код роли в JSON-контракте.
pub fn role_to_wire(role: Role) -> String {
  case role {
    Viewer -> "viewer"
    Student -> "student"
    Member -> "member"
    Editor -> "editor"
    GroupAdmin -> "group_admin"
    Owner -> "owner"
  }
}

/// Разбор роли из JSON-ответа сервера.
pub fn role_from_wire(wire: String) -> Role {
  case wire {
    "owner" -> Owner
    "group_admin" | "admin" -> GroupAdmin
    "editor" -> Editor
    "member" -> Member
    "student" -> Student
    _ -> Viewer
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

/// Жёсткое разделение каналов аутентификации (§2.4):
/// одновременная отправка Cookie+CSRF и Bearer невозможна на уровне типа.
pub type AuthChannel {
  Guest
  CookieCsrf(csrf_token: String)
  BearerAgent(token: String)
}

/// Тип группы в рабочем пространстве.
pub type GroupKind {
  ProjectGroup
  TrainingGroup
}

/// Ровно 5 канонических команд единого Command API.
/// Запрещённые команды (delete_group, ai_sign_document, force_document_status)
/// физически непредставимы в этом типе.
pub type CmsCommand {
  CreateGroup(title: String, kind: GroupKind)
  AddMember(group_id: String, target_user_id: String, role: Role)
  RemoveMember(group_id: String, target_user_id: String, reason: String)
  SetRole(
    group_id: String,
    target_user_id: String,
    new_role: Role,
    reason: String,
  )
  ArchiveGroup(group_id: String, reason: String)
}

/// Критические команды требуют серверный preview_diff_token и подтверждение человека.
/// SetRole требует preview diff и при повышении, и при понижении роли.
pub fn requires_preview_and_confirmation(cmd: CmsCommand) -> Bool {
  case cmd {
    CreateGroup(_, _) -> False
    AddMember(_, _, _) -> False
    RemoveMember(_, _, _) -> True
    SetRole(_, _, _, _) -> True
    ArchiveGroup(_, _) -> True
  }
}

/// Серверный предпросмотр изменений (POST /api/cms/commands/preview или /api/cms/ai-admin/plan).
pub type PreviewDiff {
  PreviewDiff(
    token: String,
    sha256: String,
    commands: List(CmsCommand),
    reason: String,
  )
}

/// Статус документа S-01 (только для чтения в UI — меняется строго по маршруту).
pub type DocStatus {
  Draft
  InApproval
  Registered
  Archived
}

pub fn doc_status_ru(status: DocStatus) -> String {
  case status {
    Draft -> "Черновик"
    InApproval -> "На согласовании"
    Registered -> "Зарегистрирован"
    Archived -> "В архиве"
  }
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
