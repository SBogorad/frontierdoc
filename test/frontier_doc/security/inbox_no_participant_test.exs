defmodule FrontierDoc.Security.InboxNoParticipantTest do
  @moduledoc """
  `/app` calls GET /api/messages/inbox without ?participant=. This must be 200,
  not 422 — otherwise the UI shows a false «Сервер временно недоступен» banner
  while the auth badge stays green (Aegis directive 2026-12-10, §2.2).
  """

  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Web.Router

  @opts Router.init([])

  test "GET /api/messages/inbox без participant не даёт 422" do
    conn =
      conn(:get, "/api/messages/inbox")
      |> Router.call(@opts)

    refute conn.status == 422, "inbox без participant снова дал 422: #{conn.resp_body}"
    assert conn.status in [200, 401, 403]
  end
end
