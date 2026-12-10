defmodule FrontierDoc.Stage1.Auth do
  @moduledoc """
  ADR-012 authentication policy: httpOnly cookie session + X-CSRF-Token for the
  Web UI STRICTLY XOR Bearer for agents/services. Both or neither are refused.
  Bearer tokens carry TTL and membership_epoch; stale epochs fail closed.
  """

  import Plug.Conn

  alias FrontierDoc.Stage1.Store

  @public ["/api/auth/login", "/api/auth/register", "/api/auth/invite/accept"]
  @schema "cms_group_command_api_v1"

  @doc "True when the path belongs to the Stage 1 contour."
  def stage1_path?(conn) do
    path = conn.path_info |> Enum.join("/") |> then(&("/" <> &1))
    Enum.any?(["/api/auth", "/api/cms", "/api/ai/assistant", "/api/promotion-gate"], &prefix?(path, &1))
  end

  @doc "Public endpoints establish a session and have no authentication channel."
  def public_path?(conn) do
    path = conn.path_info |> Enum.join("/") |> then(&("/" <> &1))
    path in @public
  end

  @doc """
  Resolves exactly one authentication channel. Returns `{:public, conn}` for
  login/register/invite, `{:ok, principal_or_nil, conn}` for `GET /api/auth/me`,
  or `{:ok, principal, conn}` for protected routes.
  """
  def authenticate(conn) do
    bearer = header(conn, "authorization")
    csrf = header(conn, "x-csrf-token")
    bearer? = is_binary(bearer) and String.starts_with?(bearer, "Bearer ")
    csrf? = is_binary(csrf) and byte_size(csrf) > 0
    me? = conn.method == "GET" and conn.path_info == ["api", "auth", "me"]

    cond do
      bearer? and csrf? -> {:error, 401, "AUTH_CHANNEL_AMBIGUOUS"}
      public_path?(conn) -> {:public, conn}
      me? and not bearer? and not csrf? -> me_without_headers(conn)
      bearer? -> bearer_principal(conn, bearer)
      csrf? -> csrf_principal(conn, csrf)
      true -> {:error, 401, "AUTH_CHANNEL_REQUIRED"}
    end
  end

  @doc "Error envelope shared by the auth plug and Stage 1 handlers."
  def error(conn, status, code, message \\ nil) do
    FrontierDoc.Web.RouterHelpers.json_resp(conn, status, %{
      ok: false,
      schema_version: @schema,
      error: %{
        code: code,
        http_status: status,
        message: message || String.replace(code, "_", " "),
        state_unchanged: true
      }
    })
  end

  @doc "Sets httpOnly session cookie plus a readable double-submit CSRF cookie."
  def put_session_cookies(conn, session) do
    conn
    |> Plug.Conn.put_resp_cookie("frontierdoc_session", session.id,
      http_only: true,
      secure: true,
      same_site: "Lax",
      path: "/",
      max_age: 8 * 3600
    )
    |> Plug.Conn.put_resp_cookie("frontierdoc_csrf", session.csrf_token,
      http_only: false,
      secure: true,
      same_site: "Lax",
      path: "/",
      max_age: 8 * 3600
    )
  end

  @doc "Clears both Stage 1 cookies."
  def delete_session_cookies(conn) do
    conn
    |> Plug.Conn.delete_resp_cookie("frontierdoc_session", path: "/")
    |> Plug.Conn.delete_resp_cookie("frontierdoc_csrf", path: "/")
  end

  @doc "Projects a server-side user for API responses."
  def user_view(user, groups) do
    %{
      user_id: user.user_id,
      display_name: user.display_name,
      email: user.email,
      role: user.role,
      membership_epoch: user.membership_epoch,
      groups: groups
    }
  end

  @doc "Groups visible to a user (server-derived, not from request payload)."
  def group_ids_for(user_id) do
    Store.groups()
    |> Enum.filter(fn group -> Map.has_key?(group.members, user_id) end)
    |> Enum.map(& &1.id)
  end

  defp me_without_headers(conn) do
    case session_id(conn) do
      nil -> {:ok, nil, conn}
      session_id ->
        case Store.session(session_id) do
          %{user_id: user_id} = session -> principal_for_session(conn, session, user_id)
          nil -> {:ok, nil, conn}
        end
    end
  end

  defp bearer_principal(conn, bearer) do
    token = String.replace_prefix(bearer, "Bearer ", "")

    case Store.bearer(token) do
      nil ->
        {:error, 401, "BEARER_INVALID"}

      %{user_id: user_id, membership_epoch: epoch, expires_at: expires} = record ->
        case Store.user(user_id) do
          %{membership_epoch: current} when current != epoch ->
            {:error, 403, "MEMBERSHIP_REVOKED_OR_STALE"}

          user ->
            if expires <= System.system_time(:second) do
              {:error, 401, "BEARER_EXPIRED"}
            else
              principal =
                %{
                  user_id: user_id,
                  role: user.role,
                  channel: "bearer",
                  membership_epoch: epoch,
                  delegated_by: Map.get(record, :delegated_by),
                  ceiling_rank: Map.get(record, :ceiling_rank),
                  token: token,
                  mchd_003: Map.get(user, :mchd_003, false)
                }

              {:ok, principal, assign(conn, :stage1_bearer_token, token)}
            end
        end
    end
  end

  defp csrf_principal(conn, csrf) do
    case session_id(conn) do
      nil ->
        {:error, 401, "SESSION_REQUIRED"}

      session_id ->
        case Store.session(session_id) do
          %{csrf_token: expected} when expected == csrf -> principal_for_session(conn, Store.session(session_id), session_id)
          %{csrf_token: _} -> {:error, 403, "CSRF_TOKEN_INVALID"}
          nil ->
            if conn.method == "GET" and conn.path_info == ["api", "auth", "me"] do
              {:ok, nil, conn}
            else
              {:error, 401, "SESSION_EXPIRED"}
            end
        end
    end
  end

  defp principal_for_session(conn, session, user_id) when is_map(user_id), do: principal_for_session(conn, session, user_id)
  defp principal_for_session(conn, %{user_id: user_id, membership_epoch: epoch} = session, _unused) do
    case Store.user(user_id) do
      %{membership_epoch: current} when current != epoch ->
        {:error, 403, "MEMBERSHIP_REVOKED_OR_STALE"}

      user ->
        principal = %{
          user_id: user_id,
          role: user.role,
          channel: "csrf",
          membership_epoch: epoch,
          delegated_by: nil,
          ceiling_rank: nil,
          token: session.id,
          csrf_token: session.csrf_token,
          mchd_003: Map.get(user, :mchd_003, false)
        }

        {:ok, principal, conn}
    end
  end

  defp principal_for_session(conn, nil, _user_id), do: {:ok, nil, conn}

  defp session_id(conn) do
    conn
    |> Plug.Conn.get_req_header("cookie")
    |> Enum.join("; ")
    |> Plug.Conn.Cookies.decode()
    |> Map.get("frontierdoc_session")
  end

  defp header(conn, name), do: conn |> Plug.Conn.get_req_header(name) |> List.first()

  defp prefix?(path, prefix), do: path == prefix or String.starts_with?(path, prefix <> "/")
end
