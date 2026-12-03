defmodule FrontierDoc.Web.BusRouterTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Web.BusRouter

  @now System.system_time(:second)
  @path "/tmp/hermes_bus_keys_test.json"

  setup do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    pub_b64 = Base.encode64(pub)
    fp = :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower)

    keys = %{
      "keys" => [
        %{
          "actor_id" => "hermes",
          "role" => "agent",
          "ed25519_pub_b64" => pub_b64,
          "fingerprint_sha256" => fp,
          "status" => "active",
          "expires_at" => "2028-01-01T00:00:00Z",
          "bridge_only" => false
        },
        %{
          "actor_id" => "orca-bridge",
          "role" => "bridge",
          "ed25519_pub_b64" => pub_b64,
          "fingerprint_sha256" => fp,
          "status" => "active",
          "expires_at" => "2028-01-01T00:00:00Z",
          "bridge_only" => true
        }
      ]
    }

    File.write!(@path, Jason.encode!(keys))
    former = System.get_env("FRONTIERDOC_AGENT_KEYS")
    System.put_env("FRONTIERDOC_AGENT_KEYS", @path)

    on_exit(fn ->
      case former do
        nil -> System.delete_env("FRONTIERDOC_AGENT_KEYS")
        v -> System.put_env("FRONTIERDOC_AGENT_KEYS", v)
      end

      File.rm(@path)
    end)

    %{priv: priv, pub_b64: pub_b64, fp: fp}
  end

  defp signed_headers(ctx, opts \\ %{}) do
    ts = Map.get(opts, :ts, @now)
    nonce = Map.get(opts, :nonce, "n-#{System.unique_integer([:positive])}")
    actor = Map.get(opts, :actor, "hermes")
    body = Map.get(opts, :body_sha256, String.duplicate("a", 64))

    msg = "v1\nPOST\n/api/bus/events\n#{actor}\n#{ts}\n#{nonce}\n#{body}"
    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])

    %{
      "x-actor-id" => actor,
      "x-timestamp" => to_string(ts),
      "x-nonce" => nonce,
      "x-body-sha256" => body,
      "x-signature" => Base.encode64(sig)
    }
  end

  defp params(ctx, opts \\ %{}) do
    %{
      "actor_id" => Map.get(opts, :actor, "hermes"),
      "ed25519_pub_b64" => ctx.pub_b64,
      "fingerprint_sha256" => ctx.fp,
      "key_status" => "active",
      "key_role" => Map.get(opts, :role, "agent"),
      "bridge_only" => Map.get(opts, :bridge_only, false),
      "kind" => "claim"
    }
  end

  test "валидное подписанное событие → 200 accepted", ctx do
    result = BusRouter.handle_event(%{"headers" => signed_headers(ctx), "params" => params(ctx)})
    assert result.status == 200
    assert result.accepted == true
    assert result.trust_level == "signed_key"
  end

  test "401 stale timestamp (X-Timestamp проверяется до ключа)", ctx do
    headers = signed_headers(ctx, %{ts: @now - 120})
    result = BusRouter.handle_event(%{"headers" => headers, "params" => params(ctx)})
    assert result.status == 401
    assert result.code == "STALE_TIMESTAMP"
  end

  test "401 replay одного и того же nonce", ctx do
    headers = signed_headers(ctx, %{nonce: "replay-fixed"})
    payload = %{"headers" => headers, "params" => params(ctx)}

    first = BusRouter.handle_event(payload)
    second = BusRouter.handle_event(payload)
    assert first.status == 200
    assert second.status == 401
    assert second.code == "REPLAY_DETECTED"
  end

  test "503 без реестра ключей (fail-closed, не 200)", ctx do
    System.put_env("FRONTIERDOC_AGENT_KEYS", @path <> ".missing")
    result = BusRouter.handle_event(%{"headers" => signed_headers(ctx), "params" => params(ctx)})
    assert result.status == 503
    assert result.code == "KeyRegistryUnavailable"
  end

  test "REF-07: bridge_only не получает decision/acceptance", ctx do
    headers = signed_headers(ctx, %{actor: "orca-bridge", body_sha256: String.duplicate("b", 64)})

    result =
      BusRouter.handle_event(%{
        "headers" => headers,
        "params" => params(ctx, %{actor: "orca-bridge", role: "bridge", bridge_only: true})
      })

    assert result.status == 200
    assert result.trust_level == "browser_unsigned"
  end

  test "GET /api/ws-ticket для bridge_only — только presence/read", ctx do
    ts = @now
    nonce = "ws-nonce"
    msg = "v1\nGET\n/api/ws-ticket\norca-bridge\n#{ts}\n#{nonce}\n"
    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])

    conn =
      conn(:get, "/ws-ticket?actor_id=orca-bridge&timestamp=#{ts}&nonce=#{nonce}")
      |> Plug.Conn.put_req_header("x-timestamp", to_string(ts))
      |> Plug.Conn.put_req_header("x-nonce", nonce)
      |> Plug.Conn.put_req_header("x-signature", Base.encode64(sig))
      |> BusRouter.call([])

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["trust_level"] == "browser_unsigned"
    refute "propose" in body["capabilities"]
  end

  test "сквозной smoke через главный FrontierDoc.Web.Router: forward /api/bus работает", ctx do
    headers = signed_headers(ctx)
    body = Jason.encode!(%{"headers" => headers, "params" => params(ctx)})

    conn =
      conn(:post, "/api/bus/events", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> then(fn c ->
        Enum.reduce(headers, c, fn {k, v}, acc -> Plug.Conn.put_req_header(acc, k, v) end)
      end)
      |> FrontierDoc.Web.Router.call([])

    assert conn.status == 200
    assert Jason.decode!(conn.resp_body)["accepted"] == true
  end

  test "сквозной smoke: 503 без реестра через главный Router (не 200)", ctx do
    System.put_env("FRONTIERDOC_AGENT_KEYS", @path <> ".missing")
    body = Jason.encode!(%{"headers" => signed_headers(ctx), "params" => params(ctx)})

    conn =
      conn(:post, "/api/bus/events", body)
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> FrontierDoc.Web.Router.call([])

    assert conn.status == 503
    assert Jason.decode!(conn.resp_body)["code"] == "KeyRegistryUnavailable"
  end
end
