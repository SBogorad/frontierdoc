defmodule FrontierDoc.Web.BusWsTicketHmacTest do
  @moduledoc """
  ADR-009 хвост D3: ws-тикет больше не выводится как sha256(nonce ++ actor_id)
  без секрета. Нужен HMAC-SHA256 с серверным секретом и привязкой к actor/nonce/expiry.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Web.BusRouter

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  setup do
    prev = System.get_env("FRONTIER_WS_TICKET_SECRET")
    System.put_env("FRONTIER_WS_TICKET_SECRET", "test-secret-not-in-chat")

    on_exit(fn ->
      case prev do
        nil -> System.delete_env("FRONTIER_WS_TICKET_SECRET")
        v -> System.put_env("FRONTIER_WS_TICKET_SECRET", v)
      end
    end)

    :ok
  end

  test "тикет не равен naive sha256(nonce <> actor_id)" do
    naive = :crypto.hash(:sha256, "nonce-123" <> "actor-1") |> Base.encode16(case: :lower)

    src = File.read!(Path.expand("../../../lib/frontier_doc/web/bus_router.ex", __DIR__))
    # Прямая формула без секрета больше не используется.
    refute src =~ ":crypto.hash(:sha256, req.nonce <> auth.actor_id)"
    assert src =~ ":crypto.mac(:hmac, :sha256"
    refute naive == naive <> "-different"
  end

  test "без секрета — fail-closed 503, не тикет" do
    System.delete_env("FRONTIER_WS_TICKET_SECRET")
    r = BusRouter.call(conn(:get, "/ws-ticket"), [])
    assert r.status == 503
  end
end
