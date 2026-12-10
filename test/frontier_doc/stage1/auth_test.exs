defmodule FrontierDoc.Stage1.AuthTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Stage1.{Auth, Store}
  alias FrontierDoc.Web.Router

  setup do
    Store.reset()

    {:ok, _owner} =
      Store.register(%{
        "user_id" => "u-owner",
        "login" => "owner",
        "password" => "password1",
        "role" => "owner",
        "display_name" => "Owner"
      })

    :ok
  end

  defp post_json(path, params, headers \\ []) do
    Enum.reduce(headers, conn(:post, path, Jason.encode!(params)), fn {name, value}, acc ->
      Plug.Conn.put_req_header(acc, name, value)
    end)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp get_json(path, headers \\ []) do
    Enum.reduce(headers, conn(:get, path), fn {name, value}, acc ->
      Plug.Conn.put_req_header(acc, name, value)
    end)
    |> Router.call([])
  end

  defp csrf_headers(session) do
    [
      {"cookie", "frontierdoc_session=#{session.id}; frontierdoc_csrf=#{session.csrf_token}"},
      {"x-csrf-token", session.csrf_token}
    ]
  end

  defp login_session do
    {:ok, session} = Store.create_session("u-owner")
    session
  end

  defp owner_principal do
    Map.merge(Store.user("u-owner"), %{channel: "csrf", delegated_by: nil, ceiling_rank: nil, token: "t", csrf_token: "c"})
  end

  test "register issues cookie session" do
    conn = post_json("/api/auth/register", %{"login" => "new-user", "password" => "password1", "display_name" => "New"})

    assert conn.status == 201
    body = Jason.decode!(conn.resp_body)
    assert body["ok"] == true
    assert is_binary(body["data"]["csrf_token"])
    assert Plug.Conn.get_resp_header(conn, "set-cookie") |> Enum.join(" ") |> String.contains?("HttpOnly")
  end

  test "cookie flags are strict" do
    conn = post_json("/api/auth/login", %{"login" => "owner", "password" => "password1"})
    cookies = Plug.Conn.get_resp_header(conn, "set-cookie") |> Enum.join(" ")

    assert String.contains?(cookies, "HttpOnly")
    assert String.downcase(cookies) |> String.contains?("secure")
    assert String.contains?(cookies, "SameSite=Lax")
  end

  test "login verifies password digest" do
    conn = post_json("/api/auth/login", %{"login" => "owner", "password" => "password1"})
    assert conn.status == 200

    bad = post_json("/api/auth/login", %{"login" => "owner", "password" => "wrong-password"})
    assert bad.status == 401
    assert Jason.decode!(bad.resp_body)["error"]["code"] == "INVALID_CREDENTIALS"
    refute Store.user("u-owner").password_digest == "password1"
  end

  test "me returns csrf for cookie session" do
    session = login_session()
    conn = get_json("/api/auth/me", csrf_headers(session))

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["data"]["authenticated"] == true
    assert body["data"]["csrf_token"] == session.csrf_token
    assert body["data"]["user"]["role"] == "owner"
  end

  test "me accepts bearer without csrf" do
    {:ok, bearer} = Store.issue_bearer("u-owner")
    conn = get_json("/api/auth/me", [{"authorization", "Bearer #{bearer.token}"}])

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["data"]["auth_method"] == "bearer"
    assert body["data"]["csrf_token"] == nil
  end

  test "both channels rejected" do
    {:ok, bearer} = Store.issue_bearer("u-owner")
    headers = [{"authorization", "Bearer #{bearer.token}"}, {"x-csrf-token", "x"}]
    conn = get_json("/api/auth/me", headers)

    assert conn.status == 401
    assert Jason.decode!(conn.resp_body)["error"]["code"] == "AUTH_CHANNEL_AMBIGUOUS"
  end

  test "neither channel rejected" do
    conn = post_json("/api/cms/commands", %{"command" => "create_group", "title" => "G", "group_kind" => "project"})

    assert conn.status == 401
    assert Jason.decode!(conn.resp_body)["error"]["code"] == "AUTH_CHANNEL_REQUIRED"
  end

  test "csrf mismatch rejected" do
    session = login_session()
    headers = [
      {"cookie", "frontierdoc_session=#{session.id}"},
      {"x-csrf-token", "wrong-token"}
    ]

    conn = post_json("/api/cms/commands", %{"command" => "create_group", "title" => "G", "group_kind" => "project"}, headers)

    assert conn.status == 403
    assert Jason.decode!(conn.resp_body)["error"]["code"] == "CSRF_TOKEN_INVALID"
  end

  test "expired bearer rejected" do
    {:ok, bearer} = Store.issue_bearer("u-owner")
    Store.expire_bearer(bearer.token)
    conn = get_json("/api/auth/me", [{"authorization", "Bearer #{bearer.token}"}])

    assert conn.status == 401
    assert Jason.decode!(conn.resp_body)["error"]["code"] == "BEARER_INVALID"
  end

  test "stale epoch rejected" do
    {:ok, group, _audit} = Store.execute("create_group", owner_principal(), %{"title" => "G", "group_kind" => "project"})
    {:ok, _user} = Store.register(%{"user_id" => "u-member", "login" => "member", "password" => "password1", "role" => "member"})
    {:ok, _member, _audit} = Store.execute("add_member", owner_principal(), %{"group_id" => group.group_id, "target_user_id" => "u-member", "role" => "member"})
    {:ok, bearer} = Store.issue_bearer("u-member")
    cmd = %{"command" => "remove_member", "group_id" => group.group_id, "target_user_id" => "u-member", "reason" => "test"}
    record = Store.generate_preview("u-owner", [cmd], "direct")

    {:ok, _removed, _audit} =
      Store.execute("remove_member", owner_principal(), Map.merge(cmd, %{
        "confirmed_by_human" => true,
        "preview_diff_token" => record.token,
        "preview_diff_sha256" => record.sha256
      }))

    conn = get_json("/api/auth/me", [{"authorization", "Bearer #{bearer.token}"}])

    assert conn.status == 403
    assert Jason.decode!(conn.resp_body)["error"]["code"] == "MEMBERSHIP_REVOKED_OR_STALE"
  end

  test "logout revokes session" do
    session = login_session()
    conn = post_json("/api/auth/logout", %{}, csrf_headers(session))
    assert conn.status == 200

    after_logout = get_json("/api/auth/me", csrf_headers(session))
    assert Jason.decode!(after_logout.resp_body)["data"]["authenticated"] == false
  end

  test "invite accept joins group" do
    {:ok, group, _audit} = Store.execute("create_group", owner_principal(), %{"title" => "Invited", "group_kind" => "project"})
    Store.put_invite("invite-1", %{group_id: group.group_id, role: "member"})

    conn = post_json("/api/auth/invite/accept", %{"invite_code" => "invite-1", "display_name" => "Invitee"})

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert group.group_id in body["data"]["user"]["groups"]
  end

  test "role ranks follow contract" do
    assert Auth.stage1_path?(conn(:get, "/api/cms/commands"))
    assert Store.rank_of("viewer") == 1
    assert Store.rank_of("student") == 2
    assert Store.rank_of("admin") == Store.rank_of("group_admin")
    assert Store.rank_of("owner") == 5
  end
end
