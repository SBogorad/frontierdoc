defmodule FrontierDoc.Security.AgentSignatureTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AgentSignature

  @agent "zed"
  @timestamp DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  setup do
    {:ok, pub} = Base.decode64("w5VIve1qSyJxi1DVTQg92aS9SgRz2FvensG94E6ub0I=")
    {:ok, priv} = Base.decode64("w5VIve1qSyJxi1DVTQg92aS9SgRz2FvensG94E6ub0I=")
    {:ok, {pub_key, priv_key}} = setup_keys(pub, priv)
    %{ctx: %{pub: pub_key, priv: priv_key}}
  end

  defp setup_keys(_pub, _priv) do
    seed = :crypto.strong_rand_bytes(32)
    keys = :crypto.generate_key(:eddsa, :ed25519, seed)
    {:ok, keys}
  end

  defp sign(ctx, agent_id \\ @agent, timestamp \\ @timestamp) do
    msg = AgentSignature.message("POST", "/api/dispatch", AgentSignature.body_hash("{}"), timestamp)
    sig = :crypto.sign(:eddsa, :none, msg, [ctx.priv, :ed25519])
    Base.encode64(sig)
  end

  test "валидная подпись active-ключа проходит", %{ctx: ctx} do
    # Реестр zed — active, публичный ключ из config/agent_keys.json. Для теста
    # подменяем реестр через временный файл в config, не меняя исходный.
    with_registry(ctx, "active", fn ->
      assert :ok =
               AgentSignature.verify(
                 @agent,
                 sign(ctx, @agent, @timestamp),
                 @timestamp,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("{}")
               )
    end)
  end

  test "старый timestamp отклоняется", %{ctx: ctx} do
    with_registry(ctx, "active", fn ->
      old = "2026-01-01T00:00:00Z"

      assert {:error, :stale_timestamp} =
               AgentSignature.verify(
                 @agent,
                 sign(ctx, @agent, old),
                 old,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("{}")
               )
    end)
  end

  test "изменённое тело ломает подпись", %{ctx: ctx} do
    with_registry(ctx, "active", fn ->
      assert {:error, :signature_mismatch} =
               AgentSignature.verify(
                 @agent,
                 sign(ctx),
                 @timestamp,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("mutable body")
               )
    end)
  end

  test "status retired разрешает только исторические подписи", %{ctx: ctx} do
    with_registry(ctx, "retired", fn ->
      historical = "2026-01-01T00:00:00Z"

      assert :ok =
               AgentSignature.verify(
                 @agent,
                 sign(ctx, @agent, historical),
                 historical,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("{}")
               )
    end)

    with_registry(ctx, "retired", fn ->
      assert {:error, :retired_key} =
               AgentSignature.verify(
                 @agent,
                 sign(ctx),
                 @timestamp,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("{}")
               )
    end)
  end

  test "status revoked включает KILL_SWITCH", %{ctx: ctx} do
    with_registry(ctx, "revoked", fn ->
      assert {:kill_switch, :prt_f03} =
               AgentSignature.verify(
                 @agent,
                 sign(ctx),
                 @timestamp,
                 "POST",
                 "/api/dispatch",
                 AgentSignature.body_hash("{}")
               )
    end)
  end

  test "обычный GET не требует подписи" do
    refute AgentSignature.signed_operation?("/api/state")
    refute AgentSignature.signed_operation?("/healthz")
    assert AgentSignature.signed_operation?("/api/dispatch")
    assert AgentSignature.signed_operation?("/api/simulation/monte_carlo_twin")
  end

  # Вспомогательная подстановка публичного ключа в config/agent_kya_v1.json.
  # Файл удаляется после теста; config/agent_keys.json не трогается.
  defp with_registry(ctx, status \\ "active", fun) do
    path = Path.join(File.cwd!(), "config/agent_kya_v1.json")

    payload = %{
      "agents" => [
        %{
          "agent_id" => @agent,
          "status" => status,
          "public_key_b64" => Base.encode64(ctx.pub),
          "retired_at" => "2026-06-01T00:00:00Z"
        }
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
end
