defmodule FrontierDoc.Security.AuthBusVerifierTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AuthBusVerifier, as: A

  @now 1_764_600_000

  defp keypair do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)

    key = %{
      actor_id: "hermes",
      role: "agent",
      ed25519_pub_b64: Base.encode64(pub),
      fingerprint_sha256: :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower),
      status: "active",
      expires_at: "2027-06-01T00:00:00Z",
      bridge_only: false
    }

    {key, priv}
  end

  defp request(key, priv) do
    request(key, priv, %{})
  end

  defp request(key, priv, opts) do
    req = %{
      method: "POST",
      path: "/api/bus/events",
      actor_id: key.actor_id,
      timestamp: Integer.to_string(@now),
      nonce: "nonce-" <> Integer.to_string(:erlang.unique_integer([:positive])),
      body_sha256: String.duplicate("c", 64),
      kind: "claim"
    }

    req = Map.merge(req, opts)
    sig = :crypto.sign(:eddsa, :none, A.canonical_string(req), [priv, :ed25519])
    Map.put(req, :signature, Base.encode64(sig))
  end

  test "валидная подпись проходит, trust_level = signed_key" do
    {key, priv} = keypair()
    assert {:ok, r} = A.authorize(request(key, priv), [key], @now)
    assert r.trust_level == "signed_key"
    assert r.actor_id == "hermes"
  end

  test "X-Timestamp проверяется ДО ключа: stale → 401, не 503" do
    {key, priv} = keypair()
    req = request(key, priv) |> Map.put(:timestamp, Integer.to_string(@now - 120))
    assert {:error, :stale_timestamp, 401, "STALE_TIMESTAMP"} = A.authorize(req, [], @now)
  end

  test "нет ключа / реестр недоступен → fail-closed 503" do
    {key, priv} = keypair()

    assert {:error, :key_registry_unavailable, 503, "KeyRegistryUnavailable"} =
             A.authorize(request(key, priv), [], @now)
  end

  test "BUS-06: подмена fingerprint в реестре ловится" do
    {key, priv} = keypair()
    tampered = Map.put(key, :fingerprint_sha256, String.duplicate("0", 64))

    assert {:error, :fingerprint_mismatch, 503, _} =
             A.authorize(request(tampered, priv), [tampered], @now)
  end

  test "replay одного nonce отклоняется" do
    {key, priv} = keypair()
    req = request(key, priv, %{nonce: "replay-once"})
    assert {:ok, _} = A.authorize(req, [key], @now)
    assert {:error, :replay_detected, 401, _} = A.authorize(req, [key], @now + 1)
  end

  test "bridge_only принудительно browser_unsigned и без Decision/Acceptance" do
    {key, priv} = keypair()
    bridge = %{key | actor_id: "orca-bridge", role: "bridge", bridge_only: true}

    assert {:ok, r} = A.authorize(request(bridge, priv), [bridge], @now)
    assert r.trust_level == "browser_unsigned"
    refute "decision" in r.allowed_kinds
    refute "acceptance" in r.allowed_kinds
  end

  test "неверная подпись → 401; verdict fail-closed" do
    {key, priv} = keypair()
    req = request(key, priv) |> Map.put(:signature, Base.encode64(:crypto.strong_rand_bytes(64)))
    assert {:error, :invalid_signature, 401, _} = A.authorize(req, [key], @now)
    v = A.verdict({:error, :invalid_signature, 401, "x"})
    assert v.verdict == :unavailable
  end
end
