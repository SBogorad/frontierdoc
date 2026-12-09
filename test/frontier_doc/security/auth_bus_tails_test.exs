defmodule FrontierDoc.Security.AuthBusTailsTest do
  @moduledoc """
  ADR-009 хвосты 2/3: ETS-sweep просроченных nonce и constant-time проверка тикета.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AuthBusVerifier, as: Auth
  alias FrontierDoc.Web.BusRouter

  setup do
    Auth.ensure_nonce_table()
    :ets.delete_all_objects(:auth_bus_nonces)
    prev = System.get_env("FRONTIER_WS_TICKET_SECRET")
    System.put_env("FRONTIER_WS_TICKET_SECRET", "tails-secret")

    on_exit(fn ->
      case prev do
        nil -> System.delete_env("FRONTIER_WS_TICKET_SECRET")
        v -> System.put_env("FRONTIER_WS_TICKET_SECRET", v)
      end
    end)

    :ok
  end

  test "ETS-sweep: просроченные nonce удаляются на 64-й записи" do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    pub_b64 = Base.encode64(pub)

    key = %{
      actor_id: "sweeper",
      ed25519_pub_b64: pub_b64,
      fingerprint_sha256: :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower),
      status: "active",
      expires_at: "2030-01-01T00:00:00Z",
      bridge_only: false,
      role: "agent"
    }

    # Мусор — ДО цикла: sweep сработает на 64-й валидной записи.
    # Единицы — миллисекунды, как в check_nonce/2.
    :ets.insert(:auth_bus_nonces, {{"ancient", "sweeper"}, System.system_time(:millisecond) - 1_000_000})
    assert :ets.lookup(:auth_bus_nonces, {"ancient", "sweeper"}) != []

    Enum.each(1..64, fn i ->
      now = System.system_time(:second)

      req = %{
        method: "POST",
        path: "/api/bus/events",
        actor_id: "sweeper",
        timestamp: Integer.to_string(now),
        nonce: "old-#{i}",
        body_sha256: String.duplicate("d", 64),
        kind: "claim"
      }

      sig = :crypto.sign(:eddsa, :none, Auth.canonical_string(req), [priv, :ed25519])
      {:ok, _} = Auth.authorize(Map.put(req, :signature, Base.encode64(sig)), [key], now)
    end)

    assert :ets.lookup(:auth_bus_nonces, {"ancient", "sweeper"}) == []
    assert :ets.info(:auth_bus_nonces, :size) < 70
  end

  test "verify_ws_ticket/4: constant-time сравнение, срок и nonce" do
    now = System.system_time(:second)
    expires = now + 120
    actor = "alice"
    nonce = "nonce-xyz"
    material = "ws-ticket-v2:" <> actor <> ":" <> nonce <> ":" <> Integer.to_string(expires)
    mac = :crypto.mac(:hmac, :sha256, "tails-secret", material) |> Base.encode16(case: :lower)
    ticket = "ws2." <> mac <> "." <> Integer.to_string(expires)

    assert :ok = BusRouter.verify_ws_ticket(ticket, actor, nonce, now)
    assert {:error, :invalid_ticket} = BusRouter.verify_ws_ticket(ticket, "mallory", nonce, now)
    assert {:error, :invalid_ticket} = BusRouter.verify_ws_ticket(ticket, actor, "other-nonce", now)
    assert {:error, :invalid_ticket} = BusRouter.verify_ws_ticket(ticket, actor, nonce, expires + 1)
  end
end
