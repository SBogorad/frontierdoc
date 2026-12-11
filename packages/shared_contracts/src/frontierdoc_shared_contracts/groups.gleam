//// Canonical CMS group kinds (Wave 2.1a/2.1b, synced with Archimedes).

pub type GroupKind {
  ProjectGroup
  TrainingGroup
}

pub fn to_wire_group_kind(kind: GroupKind) -> String {
  case kind {
    ProjectGroup -> "project"
    TrainingGroup -> "training"
  }
}

pub fn from_wire_group_kind(raw: String) -> Result(GroupKind, Nil) {
  case raw {
    "project" -> Ok(ProjectGroup)
    "training" -> Ok(TrainingGroup)
    _ -> Error(Nil)
  }
}
