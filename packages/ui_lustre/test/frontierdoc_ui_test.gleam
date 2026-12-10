import frontierdoc_ui/api
import frontierdoc_ui/types.{
  AddMember, ArchiveGroup, BearerAgent, CookieCsrf, CreateGroup, Editor,
  GroupAdmin, Member, Owner, ProjectGroup, RemoveMember, SetRole, Student,
  Viewer, requires_preview_and_confirmation, role_rank,
}
import gleam/http.{Post}
import gleam/http/request
import gleeunit
import gleeunit/should

pub fn main() {
  gleeunit.main()
}

pub fn rbac_role_ranks_match_ssot_test() {
  role_rank(Viewer) |> should.equal(1)
  role_rank(Student) |> should.equal(2)
  role_rank(Member) |> should.equal(2)
  role_rank(Editor) |> should.equal(3)
  role_rank(GroupAdmin) |> should.equal(4)
  role_rank(Owner) |> should.equal(5)
}

pub fn critical_commands_require_preview_test() {
  requires_preview_and_confirmation(CreateGroup("G", ProjectGroup))
  |> should.be_false
  requires_preview_and_confirmation(AddMember("g1", "u1", Member))
  |> should.be_false
  requires_preview_and_confirmation(RemoveMember("g1", "u1", "ok"))
  |> should.be_true
  requires_preview_and_confirmation(SetRole("g1", "u1", Editor, "promo"))
  |> should.be_true
  requires_preview_and_confirmation(ArchiveGroup("g1", "done"))
  |> should.be_true
}

pub fn auth_channel_strict_xor_headers_test() {
  let cookie_req =
    api.build_request(Post, "/api/cms/commands", CookieCsrf("csrf-123"), "{}")
  request.get_header(cookie_req, "x-csrf-token")
  |> should.equal(Ok("csrf-123"))
  request.get_header(cookie_req, "authorization")
  |> should.be_error

  let bearer_req =
    api.build_request(Post, "/api/cms/commands", BearerAgent("tok-999"), "{}")
  request.get_header(bearer_req, "authorization")
  |> should.equal(Ok("Bearer tok-999"))
  request.get_header(bearer_req, "x-csrf-token")
  |> should.be_error
}
