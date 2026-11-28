defmodule FrontierDoc.Security.AgentSignatureTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AgentSignature

  @agent "zed"
  @key_id "zed-key-2026"

  setup do
    seed = :crypto.strong_rand_bytes(32)
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519, seed)
    %{ctx: %{pub: pub, priv: priv}}
  end

  defp headers(ctx, overrides \\ %{}) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Map.merge(
      %{
        "x-agent-id" => @agent,
        "x-agent-key-id" => @key_id,
        "x-agent-timestamp" => DateTime.to_iso8601(now),
        "x-agent-nonce" => :crypto.strong_rand_bytes(16) |> Base.encode16(),
        "x-agent-task-id" => "TASK-#{System.unique_integer([:positive])}",
        "x-agent-signature" => "pending"
      },
      overrides
    )
  end

  defp sign(ctx, headers, body \\ "") do
    msg =
      AgentSignature.message(
        "POST",
        "/api/dispatch",
        headers["x-agent-timestamp"],
        headers["x-agent-nonce"],
        headers["x-agent-task-id"],
        AgentSignature.body_hash(body)
      )

    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])
    Map.put(headers, "x-agent-signature", Base.encode64(sig))
  end

  defp with_registry(ctx, status \\ "active", extra \\ %{}, fun) do
    path = Path.join(File.cwd!(), "config/agent_kya_v1.json")

    payload = %{
      "agents" => [
        Map.merge(
          %{
            "agent_id" => @agent,
            "key_id" => @key_id,
            "status" => status,
            "public_key_b64" => Base.encode64(ctx.pub),
            "sponsor_human_id" => "MCHD-003-TESTER",
            "autonomy_level" => "L2",
            "retired_at_utc" => "2026-06-01T00:00:00Z",
            "expires_at_utc" => "2027-01-01T00:00:00Z"
          },
          extra
        )
      ]
    }

    old = if File.exists?(path), do: File.read!(path), else: nil
    File.write!(path, Jason.encode!(payload))

    try do
      fun.()
    after
      case old do
        nil -> File.rm(path)
        content -> File.write!(path, content)
      end
    end
  end

  test "валидная подпись active-ключа проходит", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      h = sign(ctx, headers(ctx))

      assert :ok =
               AgentSignature.verify(h, %{
                 method: "POST",
                 path: "/api/dispatch",
                 body_hash: AgentSignature.body_hash("")
               })
    end)
  end

  test "KYA-F01: неверная подпись", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      h = headers(ctx) |> Map.put("x-agent-signature", Base.encode64(:crypto.strong_rand_bytes(64)))
      assert {:error, :kya_f01} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "KYA-F01: неизвестный key_id", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      h = sign(ctx, headers(ctx, %{"x-agent-key-id" => "unknown"}))
      assert {:error, :kya_f01} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "KYA-F02: retired-ключ блокирует новую операцию, но проверяет исторический WAL", %{ctx: ctx} do
    with_registry(ctx, "retired", %{}, fn ->
      h = sign(ctx, headers(ctx))
      assert {:error, :kya_f02} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})

      historical = "2026-01-01T00:00:00Z"

      old = %{
        "x-agent-id" => @agent,
        "x-agent-key-id" => @key_id,
        "x-agent-timestamp" => historical,
        "x-agent-nonce" => "historical-nonce",
        "x-agent-task-id" => "TASK-HIST",
        "x-agent-signature" => "pending"
      }

      past = sign(ctx, old)
      assert :ok = AgentSignature.verify(past, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "KYA-F03: revoked включает KILL_SWITCH", %{ctx: ctx} do
    with_registry(ctx, "revoked", %{}, fn ->
      h = sign(ctx, headers(ctx))
      assert {:kill_switch, :prt_f03} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "KYA-F04: clock skew beyond 60 seconds", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      stale = "2026-01-01T00:00:00Z"
      h = sign(ctx, headers(ctx, %{"x-agent-timestamp" => stale}))
      assert {:error, :kya_f04} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "KYA-F04: повтор nonce", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      nonce = "repeat-#{System.unique_integer([:positive])}"
      h = sign(ctx, headers(ctx, %{"x-agent-nonce" => nonce}))
      opts = %{method: "POST", path: "/api/dispatch"}
      assert :ok = AgentSignature.verify(h, opts)
      assert {:error, :kya_f04} = AgentSignature.verify(h, opts)
    end)
  end

  test "KYA-F05: нет поручителя-человека", %{ctx: ctx} do
    with_registry(ctx, "active", %{"sponsor_human_id" => nil}, fn ->
      h = sign(ctx, headers(ctx))
      assert {:error, :kya_f05} = AgentSignature.verify(h, %{method: "POST", path: "/api/dispatch"})
    end)
  end

  test "изменённое тело ломает подпись (KYA-F01)", %{ctx: ctx} do
    with_registry(ctx, "active", %{}, fn ->
      h = sign(ctx, headers(ctx))

      assert {:error, :kya_f01} =
               AgentSignature.verify(h, %{
                 method: "POST",
                 path: "/api/dispatch",
                 body_hash: AgentSignature.body_hash("mutated")
               })
    end)
  end

  test "обычный GET не требует подписи" do
    refute AgentSignature.signed_operation?("/api/state")
    refute AgentSignature.signed_operation?("/healthz")
    assert AgentSignature.signed_operation?("/api/dispatch")
    assert AgentSignature.signed_operation?("/api/simulation/monte_carlo_twin")
  end

  test "каноническая строка и коды соответствуют №359" do
    assert AgentSignature.message("POST", "/p", "T", "N", "K", "H") == "POST\n/p\nT\nN\nK\nH"
    assert length(AgentSignature.failure_codes()) == 6
    assert length(AgentSignature.headers()) == 6
  end
end
