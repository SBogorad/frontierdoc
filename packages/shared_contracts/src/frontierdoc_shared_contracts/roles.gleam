//// Canonical RBAC roles and delegation monotonicity (aligned with Archimedes r1.3 & CMS-01).

pub type Role {
  Viewer
  Student
  Member
  Editor
  GroupAdmin
  Owner
}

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

pub fn can_delegate(initiator: Role, target: Role) -> Bool {
  role_rank(target) <= role_rank(initiator)
}

pub fn to_wire_role(role: Role) -> String {
  case role {
    Viewer -> "viewer"
    Student -> "student"
    Member -> "member"
    Editor -> "editor"
    GroupAdmin -> "group_admin"
    Owner -> "owner"
  }
}

pub fn from_wire_role(raw: String) -> Result(Role, Nil) {
  case raw {
    "viewer" -> Ok(Viewer)
    "student" -> Ok(Student)
    "member" -> Ok(Member)
    "editor" -> Ok(Editor)
    "group_admin" -> Ok(GroupAdmin)
    "owner" -> Ok(Owner)
    _ -> Error(Nil)
  }
}
