defmodule FrontierDoc.Web.Stage1AuthPlug do
  @moduledoc """
  Resolves the Stage 1 authentication channel before any Stage 1 handler.

  Strict XOR: a request carries either `X-CSRF-Token` (httpOnly cookie session)
  or `Authorization: Bearer` (agent/service), never both and never neither on
  protected routes. Other contours keep their existing authentication.
  """

  import Plug.Conn

  alias FrontierDoc.Stage1.Auth

  @doc "Plug init."
  def init(opts), do: opts

  @doc "Resolves the Stage 1 authentication channel."
  def call(conn, _opts) do
    if Auth.stage1_path?(conn) do
      case Auth.authenticate(conn) do
        {:public, conn} ->
          assign(conn, :stage1_public, true)

        {:ok, nil, conn} ->
          assign(conn, :stage1_anonymous, true)

        {:ok, principal, conn} ->
          conn
          |> assign(:stage1_principal, principal)
          |> assign(:authenticated_role, principal.role)
          |> assign(:authenticated_subject, principal.user_id)

        {:error, status, code} ->
          Auth.error(conn, status, code) |> halt()
      end
    else
      conn
    end
  end
end
