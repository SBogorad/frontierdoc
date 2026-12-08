defmodule FrontierDoc.Web.BusRouterTest do
  use ExUnit.Case, async: false
  use Plug.Test

  alias FrontierDoc.Web.{BusRouter, Router}

  @now System.system_time(:second)
  @path "/tmp/hermes_bus_keys_test.json"

  setup do
    prev_secret = System.get_env("FRONTIER_WS_TICKET_SECRET")
    System.put_env("FRONTIER_WS_TICKET_SECRET", "bus-router-test-secret")

    on_exit(fn ->
      case prev_secret do
        nil -> System.delete_env("FRONTIER_WS_TICKET_SECRET")
        v -> System.put_env("FRONTIER_WS_TICKET_SECRET", v)
      end
    end)

    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    pub_b64 = Base.encode64(pub)
    fp = :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower)

    keys = %{
      "keys" => [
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

  defp json_body(ctx) do
    %{
      "kind" => "claim",
      "ed25519_pub_b64" => ctx.pub_b64,
      "fingerprint_sha256" => ctx.fp,
      "key_status" => "active",
      "key_role" => "bridge",
      "bridge_only" => true
    }
    |> Jason.encode!()
  end

  defp sign_headers(ctx, method, path, timestamp, nonce, raw_body) do
    actor = "orca-bridge"
    body_sha = :crypto.hash(:sha256, raw_body) |> Base.encode16(case: :lower)
    msg = "v1\n#{method}\n#{path}\n#{actor}\n#{to_string(timestamp)}\n#{nonce}\n#{body_sha}"
    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])

    [
      {"x-actor", actor},
      {"x-timestamp", to_string(timestamp)},
      {"x-nonce", nonce},
      {"x-signature", Base.encode64(sig)},
      {"x-pub-b64", ctx.pub_b64},
      {"x-fingerprint", ctx.fp},
      {"x-key-status", "active"},
      {"x-key-role", "bridge"},
      {"x-bridge-only", "true"}
    ]
  end

  defp put_headers(conn, headers) do
    Enum.reduce(headers, conn, fn {k, v}, acc -> Plug.Conn.put_req_header(acc, k, v) end)
  end

  defp post_event(ctx, opts \\ %{}) do
    timestamp = Map.get(opts, :timestamp, @now)
    nonce = Map.get(opts, :nonce, "n-#{System.unique_integer([:positive])}")
    raw = json_body(ctx)

    conn(:post, "/api/bus/events", raw)
    |> put_headers(sign_headers(ctx, "POST", "/api/bus/events", timestamp, nonce, raw))
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> Router.call([])
  end

  defp get_ticket(ctx, opts \\ %{}) do
    timestamp = Map.get(opts, :timestamp, @now)
    nonce = Map.get(opts, :nonce, "ws-#{System.unique_integer([:positive])}")

    conn(:get, "/api/bus/ws-ticket")
    |> put_headers(sign_headers(ctx, "GET", BusRouter.ticket_path(), timestamp, nonce, ""))
    |> Router.call([])
  end

  test "POST /api/bus/events с реальными HTTP-заголовками → 200 (REF-07 browser_unsigned)", ctx do
    conn = post_event(ctx)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["accepted"] == true
    assert body["trust_level"] == "browser_unsigned"
  end

  test "POST /api/bus/events stale timestamp → 401", ctx do
    conn = post_event(ctx, %{timestamp: @now - 120})
    assert conn.status == 401
    assert Jason.decode!(conn.resp_body)["code"] == "STALE_TIMESTAMP"
  end

  test "POST /api/bus/events replay nonce → 401", ctx do
    opts = %{nonce: "fixed-replay-nonce"}
    first = post_event(ctx, opts)
    second = post_event(ctx, opts)
    assert first.status == 200
    assert second.status == 401
    assert Jason.decode!(second.resp_body)["code"] == "REPLAY_DETECTED"
  end

  test "POST /api/bus/events без реестра ключей → 503 (fail-closed)", ctx do
    System.put_env("FRONTIERDOC_AGENT_KEYS", @path <> ".missing")
    conn = post_event(ctx)
    assert conn.status == 503
    assert Jason.decode!(conn.resp_body)["code"] == "KeyRegistryUnavailable"
  end

  test "РЕГРЕССИЯ №710: fingerprint_mismatch → fail-closed, не HTTP 500", ctx do
    # Доверенная запись с ЧУЖИМ отпечатком: подпись валидна, но ключ не тот.
    # До фикса `case {auth_result, Referee.verify_actor(ctx)}` не покрывал
    # смешанную комбинацию {{:error, :fingerprint_mismatch, 503, _}, {:ok, _}},
    # падал CaseClauseError и отдавал пустой HTTP 500 (найдено на проде).
    wrong = %{
      "keys" => [
        %{
          "actor_id" => "orca-bridge",
          "role" => "bridge",
          "ed25519_pub_b64" => ctx.pub_b64,
          "fingerprint_sha256" => String.duplicate("0", 64),
          "status" => "active",
          "expires_at" => "2028-01-01T00:00:00Z",
          "bridge_only" => true
        }
      ]
    }

    File.write!(@path, Jason.encode!(wrong))
    conn = post_event(ctx)

    refute conn.status == 500, "fingerprint_mismatch не должен давать 500: #{conn.resp_body}"
    assert conn.status in [401, 403, 503]
    body = Jason.decode!(conn.resp_body)
    assert body["accepted"] == false
    assert is_binary(body["code"]) and body["code"] != ""
  end

  test "числовой timestamp не вызывает 500 (Integer.parse/2 защищён to_string/1)", ctx do
    raw = json_body(ctx)
    nonce = "numeric-ts-ok"

    conn =
      conn(:post, "/api/bus/events", raw)
      |> put_headers(sign_headers(ctx, "POST", "/api/bus/events", @now, nonce, raw))
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Router.call([])

    assert conn.status in [200, 401]
    refute conn.status == 500
  end

  test "GET /api/bus/ws-ticket с реальными заголовками → 200, только presence/read", ctx do
    conn = get_ticket(ctx)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["trust_level"] == "browser_unsigned"
    refute "propose" in body["capabilities"]
  end

  test "GET /api/bus/ws-ticket stale → 401", ctx do
    conn = get_ticket(ctx, %{timestamp: @now - 120})
    assert conn.status == 401
    assert Jason.decode!(conn.resp_body)["code"] == "STALE_TIMESTAMP"
  end

  test "путь билета зафиксирован единым для роутера и подписи" do
    assert BusRouter.ticket_path() == "/api/bus/ws-ticket"
  end

  test "РЕГРЕССИЯ 672: X-Bridge-Only: false не снимает принудительный browser_unsigned (acceptance → отказ)", ctx do
    raw = Jason.encode!(%{"kind" => "acceptance"})

    conn =
      conn(:post, "/api/bus/events", raw)
      |> put_headers(sign_headers(ctx, "POST", "/api/bus/events", @now, "esc-bridge", raw))
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("x-bridge-only", "false")
      |> Plug.Conn.put_req_header("x-key-role", "owner")
      |> Plug.Conn.put_req_header("x-key-status", "active")
      |> Plug.Conn.put_req_header("x-pub-b64", "attacker")
      |> Plug.Conn.put_req_header("x-fingerprint", "attacker")
      |> Router.call([])

    assert conn.status in [401, 403]
  end

  test "РЕГРЕССИЯ 672: X-Key-Role: owner не даёт human_verified ключу cloud" do
    # Запись в реестре: cloud (не owner). Атакующий шлёт X-Key-Role: owner.
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    fp = :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower)

    File.write!(
      @path,
      Jason.encode!(%{
        "keys" => [
          %{
            "actor_id" => "orca-bridge",
            "role" => "cloud",
            "ed25519_pub_b64" => Base.encode64(pub),
            "fingerprint_sha256" => fp,
            "status" => "active",
            "expires_at" => "2028-01-01T00:00:00Z",
            "bridge_only" => false
          }
        ]
      })
    )

    ctx = %{priv: priv, pub_b64: Base.encode64(pub), fp: fp}
    raw = Jason.encode!(%{"kind" => "claim"})

    conn =
      conn(:post, "/api/bus/events", raw)
      |> put_headers(sign_headers(ctx, "POST", "/api/bus/events", @now, "esc-role", raw))
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("x-key-role", "owner")
      |> Router.call([])

    assert conn.status in [200, 401]

    if conn.status == 200 do
      assert Jason.decode!(conn.resp_body)["trust_level"] == "signed_key"
    end
  end

  test "реальный клиент: только Authorization + 4 подписных заголовка → 200", ctx do
    raw = Jason.encode!(%{"kind" => "claim"})
    ts = @now
    nonce = "minimal-client"
    body_sha = :crypto.hash(:sha256, raw) |> Base.encode16(case: :lower)
    msg = "v1\nPOST\n/api/bus/events\norca-bridge\n#{ts}\n#{nonce}\n#{body_sha}"
    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])

    conn =
      conn(:post, "/api/bus/events", raw)
      |> Plug.Conn.put_req_header("authorization", "Bearer test-token")
      |> Plug.Conn.put_req_header("content-type", "application/json")
      |> Plug.Conn.put_req_header("x-actor", "orca-bridge")
      |> Plug.Conn.put_req_header("x-timestamp", to_string(ts))
      |> Plug.Conn.put_req_header("x-nonce", nonce)
      |> Plug.Conn.put_req_header("x-signature", Base.encode64(sig))
      |> Router.call([])

    assert conn.status == 200
    assert Jason.decode!(conn.resp_body)["trust_level"] == "browser_unsigned"
  end
end
