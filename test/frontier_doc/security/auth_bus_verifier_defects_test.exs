defmodule FrontierDoc.Security.AuthBusVerifierDefectsTest do
  @moduledoc """
  ADR-009 разд. 6: три дефекта auth_bus_verifier на актуальной ветке.

  D1: allowed_kinds вычисляется, но не применяется — kind вне списка проходит.
  D2: nonce пишется до проверки подписи — фейковый запрос сжигает чужой nonce.
  D3: билет ws-... = sha256(nonce ++ actor_id) без секрета/хранилища.
  """
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.AuthBusVerifier, as: V

  setup do
    V.ensure_nonce_table()
    :ets.delete_all_objects(:auth_bus_nonces)
    :ok
  end

  defp keypair do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    {Base.encode64(pub), Base.encode64(priv), pub}
  end

  defp signed_req(pub_b64, priv_b64, overrides \\ %{}) do
    base = %{
      method: "POST",
      path: "/api/bus/events",
      actor_id: "bridge-agent",
      timestamp: Integer.to_string(System.system_time(:second)),
      nonce: "n-#{System.unique_integer([:positive])}",
      body_sha256: :crypto.hash(:sha256, "body") |> Base.encode16(case: :lower),
      kind: "claim"
    }

    req = Map.merge(base, overrides)
    sig = :crypto.sign(:eddsa, :none, V.canonical_string(req), [Base.decode64!(priv_b64), :ed25519])
    Map.put(req, :signature, Base.encode64(sig))
  end

  defp key(pub_b64, extra \\ %{}) do
    Map.merge(
      %{
        actor_id: "bridge-agent",
        ed25519_pub_b64: pub_b64,
        fingerprint_sha256: :crypto.hash(:sha256, Base.decode64!(pub_b64)) |> Base.encode16(case: :lower),
        status: "active",
        expires_at: "2030-01-01T00:00:00Z",
        bridge_only: true
      },
      extra
    )
  end

  test "D1 RED: kind вне allowed_kinds отклоняется" do
    {pub_b64, priv_b64, _pub} = keypair()
    req = signed_req(pub_b64, priv_b64, %{kind: "decision"})

    # bridge_only не должен подписывать decision — ожидаем отказ.
    assert {:error, :kind_not_allowed, 401, _} = V.authorize(req, [key(pub_b64)])
  end

  test "D2 RED: битовая подпись не сжигает nonce добросовестного запроса" do
    {pub_b64, priv_b64, _pub} = keypair()
    good = signed_req(pub_b64, priv_b64)

    # Фейковый запрос с тем же nonce, но испорченной подписью.
    fake = Map.put(good, :signature, "AAAA")
    assert {:error, :invalid_signature, 401, _} = V.authorize(fake, [key(pub_b64)])

    # Повтор добросовестного запроса с тем же nonce обязан пройти.
    assert {:ok, _} = V.authorize(good, [key(pub_b64)])
  end

  test "D3 RED: ws-тикет не выводится из одного лишь nonce+actor_id" do
    # Детерминированный тикет без секрета — проверяем, что модуль не практикует
    # такую схему (ожидаемая форма: HMAC с секретом реестра).
    nonce = "replay-me"
    actor = "bridge-agent"
    naive = :crypto.hash(:sha256, nonce <> actor) |> Base.encode16(case: :lower)

    src = File.read!(Path.expand("../../../lib/frontier_doc/security/auth_bus_verifier.ex", __DIR__))
    refute src =~ ":crypto.hash(:sha256, nonce <> actor)"
    refute src =~ naive
  end
end
