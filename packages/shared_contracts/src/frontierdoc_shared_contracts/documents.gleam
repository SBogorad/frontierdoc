//// S-01 document status, visibility, and archive route helpers (Legal Prohibition #3).

pub type DocStatus {
  Draft
  InReview
  Signed
  Archived
}

pub type DocVisibility {
  GroupShared
  UserPrivate
}

/// Canonical S-01 archive route (always POST, never DELETE).
pub fn archive_route_path(doc_id: String) -> String {
  "/api/s01/documents/" <> doc_id <> "/archive"
}

pub fn restore_route_path(doc_id: String) -> String {
  "/api/s01/documents/" <> doc_id <> "/restore"
}
