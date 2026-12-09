defmodule FrontierDoc.Web.Year1885SimRouterTest do
  @moduledoc """
  v0.2.0: HTTP /api/sim/year1885/* — алиасы, 241 акт, интервенция через inbox.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.Web.Router
  alias FrontierDocHistorical.Year1885, as: Sim

  @token "y1885-token"

  setup do
    prev_flag = System.get_env("FRONTIERDOC_HISTORICAL_1885")
    System.put_env("FRONTIERDOC_HISTORICAL_1885", "1")
    prev = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_app = Application.get_env(:frontier_doc, :require_api_auth)
    System.put_env("FRONTIERDOC_API_TOKENS", @token <> ":tester")
    Application.put_env(:frontier_doc, :require_api_auth, true)
    Sim.reset()

    on_exit(fn ->
      case prev_flag do
        nil -> System.delete_env("FRONTIERDOC_HISTORICAL_1885")
        v -> System.put_env("FRONTIERDOC_HISTORICAL_1885", v)
      end

      case prev do
        nil -> System.delete_env("FRONTIERDOC_API_TOKENS")
        v -> System.put_env("FRONTIERDOC_API_TOKENS", v)
      end

      case prev_app do
        nil -> Application.delete_env(:frontier_doc, :require_api_auth)
        v -> Application.put_env(:frontier_doc, :require_api_auth, v)
      end
    end)

    :ok
  end

  defp get(path) do
    conn(:get, path)
    |> put_req_header("authorization", "Bearer " <> @token)
    |> Router.call([])
  end

  defp post(path, body) do
    conn(:post, path, Jason.encode!(body))
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer " <> @token)
    |> Router.call([])
  end

  test "state/run/reset/step по HTTP" do
    assert get("/api/sim/year1885/state").status == 200

    r = post("/api/sim/year1885/run", %{})
    assert r.status == 200
    body = Jason.decode!(r.resp_body)
    assert body["total_events"] == 241
    assert body["delivered"] == 241

    assert post("/api/sim/year1885/step", %{}).status == 200
    assert post("/api/sim/year1885/reset", %{}).status == 200
  end

  test "intervene governor → messages/inbox, чужой агент — 403" do
    r = post("/api/sim/year1885/intervene", %{"role" => "governor", "text" => "Проверка"})
    assert r.status == 200
    mid = Jason.decode!(r.resp_body)["message_id"]
    assert mid =~ "msg-"

    assert post("/api/sim/year1885/intervene", %{"role" => "railway_chief", "text" => "хак"}).status == 403
  end

  test "алиасы в state" do
    r = get("/api/sim/year1885/state")
    assert r.status == 200
    event = Jason.decode!(r.resp_body)["events"] |> hd()

    for key <- ~w(from_role to_role verdict block_reason) do
      assert Map.has_key?(event, key)
    end
  end
end
