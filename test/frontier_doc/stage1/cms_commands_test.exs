defmodule FrontierDoc.Stage1.CmsCommandsTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Stage1.Store
  alias FrontierDoc.Web.Router

  setup do
    Store.reset()
    register("u-owner", "owner", "owner")
    register("u-member", "member", "member")
    {:ok, group, _audit} = Store.execute("create_group", principal("u-owner"), %{"title" => "Team", "group_kind" => "project"})
    %{group_id: group.group_id}
  end

  defp register(id, login, role) do
    {:ok, _user} = Store.register(%{"user_id" => id, "login" => login, "password" => "password1", "role" => role})
    :ok
  end

  defp principal(user_id) do
    Map.merge(Store.user(user_id), %{channel: "csrf", delegated_by: nil, ceiling_rank: nil})
  end

  defp session(user_id) do
    {:ok, value} = Store.create_session(user_id)
    value
  end

  defp csrf_headers(value) do
    [
      {"cookie", "frontierdoc_session=#{value.id}; frontierdoc_csrf=#{value.csrf_token}"},
      {"x-csrf-token", value.csrf_token}
    ]
  end

  defp bearer_headers(token), do: [{"authorization", "Bearer #{token}"}]

  defp post_json(path, params, headers) do
    Enum.reduce(headers, conn(:post, path, Jason.encode!(params)), fn {name, value}, acc ->
      Plug.Conn.put_req_header(acc, name, value)
    end)
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp code(conn), do: Jason.decode!(conn.resp_body)["error"]["code"]

  defp preview_payload(group_id) do
    %{"command" => "remove_member", "group_id" => group_id, "target_user_id" => "u-member", "reason" => "test"}
  end

  defp issue_preview(endpoint, command) do
    conn = post_json(endpoint, %{"commands" => [command]}, csrf_headers(session("u-owner")))
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)["data"]
    {body["preview_diff_token"], body["preview_diff_sha256"]}
  end

  defp confirmed(payload, token, sha) do
    Map.merge(payload, %{
      "preview_diff_token" => token,
      "preview_diff_sha256" => sha,
      "human_confirmed_by" => "u-owner"
    })
  end

  test "preview and plan share server generator", %{group_id: group_id} do
    command = preview_payload(group_id)
    {tok1, sha1} = issue_preview("/api/cms/commands/preview", command)
    {tok2, sha2} = issue_preview("/api/cms/ai-admin/plan", command)

    assert is_binary(tok1) and is_binary(tok2)
    assert Store.preview(tok1).sha256 == sha1
    assert Store.preview(tok2).sha256 == sha2
    assert Store.preview(tok1).commands == Store.preview(tok2).commands
  end

  test "create_group applies via unified endpoint" do
    conn = post_json("/api/cms/commands", %{"command" => "create_group", "title" => "New", "group_kind" => "training"}, csrf_headers(session("u-owner")))

    assert conn.status == 200
    group_id = Jason.decode!(conn.resp_body)["data"]["group_id"]
    assert Store.group(group_id).group_kind == "training"
  end

  test "add_member obeys role ceiling", %{group_id: group_id} do
    conn = post_json("/api/cms/commands", %{"command" => "add_member", "group_id" => group_id, "target_user_id" => "u-member", "role" => "editor"}, csrf_headers(session("u-owner")))

    assert conn.status == 200
    assert Store.group(group_id).members["u-member"] == "editor"
  end

  test "delegated agent cannot add above ceiling", %{group_id: group_id} do
    {:ok, agent} = Store.issue_bearer("u-owner", "u-owner", 4)

    conn = post_json("/api/cms/commands", %{"command" => "add_member", "group_id" => group_id, "target_user_id" => "u-member", "role" => "owner"}, bearer_headers(agent.token))

    assert conn.status == 403
    assert code(conn) == "DELEGATION_ESCALATION_FORBIDDEN"
  end

  test "critical command needs human confirmation", %{group_id: group_id} do
    payload = Map.put(preview_payload(group_id), "confirmed_by_human", false)
    conn = post_json("/api/cms/commands", payload, csrf_headers(session("u-owner")))

    assert conn.status == 412
    assert code(conn) == "PREVIEW_CONFIRMATION_REQUIRED"
  end

  test "confirmed boolean without token rejected", %{group_id: group_id} do
    Store.execute("add_member", principal("u-owner"), %{"group_id" => group_id, "target_user_id" => "u-member", "role" => "member"})
    payload = Map.put(preview_payload(group_id), "confirmed_by_human", true)
    conn = post_json("/api/cms/commands", payload, csrf_headers(session("u-owner")))

    assert conn.status == 412
    assert code(conn) == "PREVIEW_TOKEN_REQUIRED"
  end

  test "critical command with preview applies once", %{group_id: group_id} do
    Store.execute("add_member", principal("u-owner"), %{"group_id" => group_id, "target_user_id" => "u-member", "role" => "member"})
    command = preview_payload(group_id)
    {token, sha} = issue_preview("/api/cms/commands/preview", command)
    headers = csrf_headers(session("u-owner"))

    first = post_json("/api/cms/commands", confirmed(command, token, sha), headers)
    assert first.status == 200
    refute Map.has_key?(Store.group(group_id).members, "u-member")

    second = post_json("/api/cms/commands", confirmed(command, token, sha), headers)
    assert second.status == 412
    assert code(second) == "PREVIEW_CONFIRMATION_REQUIRED"
  end

  test "set_role promotion requires preview", %{group_id: group_id} do
    Store.execute("add_member", principal("u-owner"), %{"group_id" => group_id, "target_user_id" => "u-member", "role" => "member"})
    payload = %{"command" => "set_role", "group_id" => group_id, "target_user_id" => "u-member", "new_role" => "editor", "confirmed_by_human" => true}

    conn = post_json("/api/cms/commands", payload, csrf_headers(session("u-owner")))

    assert conn.status == 412
    assert code(conn) == "PREVIEW_TOKEN_REQUIRED"
  end

  test "set_role demotion requires preview", %{group_id: group_id} do
    Store.execute("add_member", principal("u-owner"), %{"group_id" => group_id, "target_user_id" => "u-member", "role" => "editor"})
    payload = %{"command" => "set_role", "group_id" => group_id, "target_user_id" => "u-member", "new_role" => "member", "confirmed_by_human" => true}

    conn = post_json("/api/cms/commands", payload, csrf_headers(session("u-owner")))

    assert conn.status == 412
    assert code(conn) == "PREVIEW_TOKEN_REQUIRED"
  end

  test "archive_group requires owner", %{group_id: group_id} do
    payload = %{"command" => "archive_group", "group_id" => group_id, "reason" => "done", "confirmed_by_human" => true}
    conn = post_json("/api/cms/commands", payload, csrf_headers(session("u-member")))

    assert conn.status == 403
    assert code(conn) == "RBAC_ROLE_INSUFFICIENT"
  end

  test "archive_group succeeds for owner", %{group_id: group_id} do
    command = %{"command" => "archive_group", "group_id" => group_id, "reason" => "done"}
    {token, sha} = issue_preview("/api/cms/commands/preview", command)

    conn = post_json("/api/cms/commands", confirmed(command, token, sha), csrf_headers(session("u-owner")))

    assert conn.status == 200
    assert Store.group(group_id).archived == true
  end

  test "delete_group forbidden" do
    conn = post_json("/api/cms/commands", %{"command" => "delete_group"}, csrf_headers(session("u-owner")))

    assert conn.status == 405
    assert code(conn) == "PHYSICAL_DELETE_FORBIDDEN"
  end

  test "ai_sign_document forbidden" do
    conn = post_json("/api/cms/commands", %{"command" => "ai_sign_document"}, csrf_headers(session("u-owner")))

    assert conn.status == 403
    assert code(conn) == "AI_ESIGNATURE_FORBIDDEN"
  end

  test "force_document_status forbidden" do
    conn = post_json("/api/cms/commands", %{"command" => "force_document_status"}, csrf_headers(session("u-owner")))

    assert conn.status == 403
    assert code(conn) == "WORKFLOW_STATUS_OVERRIDE_FORBIDDEN"
  end

  test "delegation ceiling at issuance" do
    result = Store.issue_bearer("u-owner", "u-member", 5)
    assert result == {:error, 403, "DELEGATION_ESCALATION_FORBIDDEN"}
  end

  test "audit records preview sha", %{group_id: group_id} do
    Store.execute("add_member", principal("u-owner"), %{"group_id" => group_id, "target_user_id" => "u-member", "role" => "member"})
    command = preview_payload(group_id)
    {token, sha} = issue_preview("/api/cms/commands/preview", command)
    assert post_json("/api/cms/commands", confirmed(command, token, sha), csrf_headers(session("u-owner"))).status == 200

    audit = Store.audit() |> List.last()
    assert audit.preview_diff_sha256 == sha
    assert audit.channel == "csrf"
    assert is_integer(audit.merkle_audit_seq)
  end
end
