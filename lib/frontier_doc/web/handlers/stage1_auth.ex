defmodule FrontierDoc.Web.Handlers.Stage1Auth do
  @moduledoc "HTTP adapter for /api/auth/* (ADR-012 Stage 1)."

  import FrontierDoc.Web.RouterHelpers

  alias FrontierDoc.Stage1.{Auth, Store}

  @schema "cms_group_command_api_v1"

  def login(conn, params) do
    login = Map.get(params, "login") || Map.get(params, "email")

    case Store.verify_login(login, Map.get(params, "password")) do
      {:ok, user} -> session_response(conn, user, 200, Map.get(params, "channel"))
      {:error, status, code} -> Auth.error(conn, status, code)
    end
  end

  def register(conn, params) do
    case Store.register_public(params) do
      {:ok, user} -> session_response(conn, user, 201, Map.get(params, "channel"))
      {:error, status, code} -> Auth.error(conn, status, code)
    end
  end

  def accept_invite(conn, params) do
    code = Map.get(params, "invite_code")

    case Store.invite(code) do
      nil ->
        Auth.error(conn, 404, "INVITE_NOT_FOUND")

      %{role: role} ->
        user = invite_user(params, code, role)

        case Store.accept_invite(code, user.user_id) do
          {:ok, _group_id} -> session_response(conn, user, 200, nil)
          {:error, status, error_code} -> Auth.error(conn, status, error_code)
        end
    end
  end

  def logout(conn, _params) do
    principal = conn.assigns[:stage1_principal]

    case principal do
      %{channel: "csrf", token: token} -> Store.delete_session(token)
      %{channel: "bearer", token: token} -> Store.delete_bearer(token)
      _ -> :ok
    end

    Auth.delete_session_cookies(conn)
    |> json_resp(200, %{ok: true, schema_version: @schema, data: %{authenticated: false}, audit_id: "audit-logout"})
  end

  def me(conn, _params) do
    case conn.assigns[:stage1_principal] do
      nil ->
        json_resp(conn, 200, %{
          ok: true,
          schema_version: @schema,
          data: %{authenticated: false, auth_method: "none", csrf_token: nil, groups: []},
          audit_id: "audit-me-anon"
        })

      principal ->
        user = Store.user(principal.user_id)
        groups = Auth.group_ids_for(principal.user_id)

        data = %{
          authenticated: true,
          auth_method: principal.channel,
          user: Auth.user_view(user, groups),
          csrf_token: Map.get(principal, :csrf_token),
          groups: groups,
          membership_epoch: principal.membership_epoch
        }

        json_resp(conn, 200, %{ok: true, schema_version: @schema, data: data, audit_id: "audit-me"})
    end
  end

  defp session_response(conn, user, status, channel) do
    case channel do
      "bearer" ->
        case Store.issue_bearer(user.user_id) do
          {:ok, bearer} ->
            data = %{user: Auth.user_view(user, []), bearer_token: bearer.token, expires_at: bearer.expires_at}
            json_resp(conn, status, %{ok: true, schema_version: @schema, data: data, audit_id: "audit-login"})

          {:error, code_status, code} ->
            Auth.error(conn, code_status, code)
        end

      _ ->
        case Store.create_session(user.user_id) do
          {:ok, session} ->
            data = %{user: Auth.user_view(user, Auth.group_ids_for(user.user_id)), csrf_token: session.csrf_token}

            conn
            |> Auth.put_session_cookies(session)
            |> json_resp(status, %{ok: true, schema_version: @schema, data: data, audit_id: "audit-login"})

          {:error, code_status, code} ->
            Auth.error(conn, code_status, code)
        end
    end
  end

  defp invite_user(params, code, role) do
    login = "invite:" <> String.downcase(code)

    case Store.user_by_login(login) do
      nil ->
        {:ok, user} =
          Store.register(%{
            "login" => login,
            "password" => :crypto.strong_rand_bytes(24) |> Base.url_encode64(padding: false),
            "display_name" => Map.get(params, "display_name") || "Приглашённый участник",
            "role" => role
          })

        user

      user ->
        user
    end
  end
end
