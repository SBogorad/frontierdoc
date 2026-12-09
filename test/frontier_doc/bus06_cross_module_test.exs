defmodule FrontierDoc.Security.Bus06CrossModuleTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AuthBusVerifier, as: Auth
  alias FrontierDoc.Security.InteropBusReferee, as: Ref

  @now 1_764_600_000

  defp keypair(actor \\ "hermes") do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    pub_b64 = Base.encode64(pub)

    entry = %{
      actor_id: actor,
      role: "agent",
      ed25519_pub_b64: pub_b64,
      fingerprint_sha256: :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower),
      status: "active",
      expires_at: "2027-06-01T00:00:00Z",
      bridge_only: false
    }

    {entry, priv, pub_b64}
  end

  defp signed_request(entry, priv) do
    req = %{
      method: "POST",
      path: "/api/bus/events",
      actor_id: entry.actor_id,
      timestamp: Integer.to_string(@now),
      nonce: "x-" <> Integer.to_string(:erlang.unique_integer([:positive])),
      body_sha256: String.duplicate("c", 64),
      kind: "claim"
    }

    sig = :crypto.sign(:eddsa, :none, Auth.canonical_string(req), [priv, :ed25519])
    Map.put(req, :signature, Base.encode64(sig))
  end

  defp referee_ctx(entry) do
    %{
      actor_id: entry.actor_id,
      signature_valid: true,
      ed25519_pub_b64: entry.ed25519_pub_b64,
      fingerprint_sha256: entry.fingerprint_sha256,
      key_status: entry.status,
      key_role: entry.role,
      bridge_only: entry.bridge_only,
      now_unix_sec: @now,
      request_unix_sec: @now,
      key_registry_available: true,
      nonce: "ctx-" <> Integer.to_string(:erlang.unique_integer([:positive]))
    }
  end

  test "один реальный ключ: оба модуля дают PASS по BUS-06" do
    {entry, priv, _pub_b64} = keypair()

    assert {:ok, auth_result} = Auth.authorize(signed_request(entry, priv), [entry], @now)
    assert auth_result.key_fingerprint == entry.fingerprint_sha256

    assert {:ok, verified} = Ref.verify_actor(referee_ctx(entry))
    assert verified.key_fingerprint == entry.fingerprint_sha256
    assert verified.trust_level == :signed_key
  end

  test "подмена fingerprint: оба модуля дают FAIL" do
    {entry, priv, _pub_b64} = keypair()
    tampered = Map.put(entry, :fingerprint_sha256, String.duplicate("0", 64))

    assert {:error, :fingerprint_mismatch, 503, _} = Auth.authorize(signed_request(tampered, priv), [tampered], @now)
    assert {:error, :bus06_fingerprint_mismatch} = Ref.verify_actor(referee_ctx(tampered))
  end

  test "канон decoded pubkey: sha256(base64-строки) НЕ принимается ни одним модулем" do
    {entry, priv, pub_b64} = keypair()
    wrong_fp = :crypto.hash(:sha256, pub_b64) |> Base.encode16(case: :lower)
    wrong = Map.put(entry, :fingerprint_sha256, wrong_fp)

    assert {:error, :fingerprint_mismatch, 503, _} = Auth.authorize(signed_request(wrong, priv), [wrong], @now)
    refute Ref.valid_bus06_fingerprint?(pub_b64, wrong_fp)
  end

  test "bridge_only ключ проходит оба канона и остаётся browser_unsigned" do
    {entry, priv, _pub_b64} = keypair("orca-bridge")
    bridge = %{entry | actor_id: "orca-bridge", role: "bridge", bridge_only: true}

    assert {:ok, a} = Auth.authorize(signed_request(bridge, priv), [bridge], @now)
    assert a.trust_level == "browser_unsigned"

    assert {:ok, r} = Ref.verify_actor(referee_ctx(bridge))
    assert r.trust_level == :browser_unsigned
  end
end
