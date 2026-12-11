//// Unified Group Command API command kinds (CMS-02 / CMS-03).

pub type GroupCommandKind {
  CreateGroup
  AddMember
  RemoveMember
  SetRole
  ArchiveGroup
}

pub fn is_critical_command(cmd: GroupCommandKind) -> Bool {
  case cmd {
    RemoveMember | SetRole | ArchiveGroup -> True
    CreateGroup | AddMember -> False
  }
}

pub fn to_wire_command(cmd: GroupCommandKind) -> String {
  case cmd {
    CreateGroup -> "create_group"
    AddMember -> "add_member"
    RemoveMember -> "remove_member"
    SetRole -> "set_role"
    ArchiveGroup -> "archive_group"
  }
}

/// Strictly rejects forbidden commands (`delete_group`, `ai_sign_document`).
pub fn from_wire_command(raw: String) -> Result(GroupCommandKind, Nil) {
  case raw {
    "create_group" -> Ok(CreateGroup)
    "add_member" -> Ok(AddMember)
    "remove_member" -> Ok(RemoveMember)
    "set_role" -> Ok(SetRole)
    "archive_group" -> Ok(ArchiveGroup)
    _ -> Error(Nil)
  }
}
