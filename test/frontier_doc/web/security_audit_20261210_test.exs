defmodule FrontierDoc.Web.SecurityAudit20261210Test do
  @moduledoc """
  Regression proofs for the 2026-12-10 security audit. These five findings
  were reproduced as RED and are now part of the normal mandatory suite.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.Messages
  alias FrontierDoc.Security.V57TrustGuard
  alias FrontierDoc.Web.IdempotencyPlug
  alias FrontierDoc.Web.Router
  alias FrontierDoc.WebRtcSignaling

  @alice_token "security-audit-alice-token"
  @bob_token "security-audit-bob-token"

  setup do
    previous = System.get_env("FRONTIERDOC_API_TOKENS")
    previous_auth = Application.get_env(:frontier_doc, :require_api_auth)
    previous_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)

    System.put_env(
      "FRONTIERDOC_API_TOKENS",
      "#{@alice_token}:tester:alice,#{@bob_token}:tester:bob"
    )

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    IdempotencyPlug.clear_cache()

    if Process.whereis(Messages) do
      :ets.delete_all_objects(:frontier_doc_messages_store)
    else
      {:ok, _} = Messages.start_link()
    end

    on_exit(fn ->
      IdempotencyPlug.clear_cache()
      :ets.delete_all_objects(:frontier_doc_messages_store)
      restore_env("FRONTIERDOC_API_TOKENS", previous)
      restore_app(:require_api_auth, previous_auth)
      restore_app(:allow_anonymous_api, previous_anon)
    end)

    :ok
  end

  test "SEC-RBAC-01: tester must not fall back to caesar authority" do
    response =
      post(@alice_token, "/api/dispatch", %{
        "doc_id" => "SEC-RBAC-01-#{System.unique_integer([:positive])}",
        "title" => "Privilege escalation probe",
        "amount_sesterces" => 500_000,
        "target_units" => ["PROV-GALLIA"]
      })

    body = Jason.decode!(response.resp_body)
    refute body["result"] == "broadcasted"
    refute inspect(body) =~ "Генерал-прокурор"
  end

  test "SEC-MSG-01: one token cannot read another participant inbox" do
    assert post(@alice_token, "/api/messages/send", %{
             "from" => "alice",
             "to" => "bob",
             "subject" => "private",
             "body" => "alice-private-marker"
           }).status == 201

    response = get(@bob_token, "/api/messages/inbox?participant=alice")
    assert response.status == 403
    refute response.resp_body =~ "alice-private-marker"
  end

  test "SEC-MSG-02: sender and acknowledgement actor must come from token identity" do
    response =
      post(@bob_token, "/api/messages/send", %{
        "from" => "alice",
        "to" => "bob",
        "subject" => "forgery",
        "body" => "bob-is-not-alice"
      })

    assert response.status == 403
    assert Jason.decode!(response.resp_body)["error"] == "actor_mismatch"
  end

  test "SEC-IDEM-01: idempotency replay is scoped to actor and request body" do
    key = "security-audit-shared-key"

    first =
      post(
        @alice_token,
        "/api/messages/send",
        %{
          "from" => "alice",
          "to" => "bob",
          "subject" => "first",
          "body" => "alice-idempotency-marker"
        },
        [{"x-idempotency-key", key}]
      )

    second =
      post(
        @bob_token,
        "/api/messages/send",
        %{
          "from" => "bob",
          "to" => "alice",
          "subject" => "second",
          "body" => "bob-idempotency-marker"
        },
        [{"x-idempotency-key", key}]
      )

    assert first.status == 201
    assert second.status == 201
    refute Plug.Conn.get_resp_header(second, "x-idempotency-replayed") == ["true"]
    assert second.resp_body =~ "bob-idempotency-marker"
  end

  test "SEC-RTC-01: a second join cannot take over an existing peer identity" do
    sig = start_supervised!({WebRtcSignaling, name: :"sec_rtc_#{System.unique_integer([:positive])}"})
    {alice_pub, _alice_priv} = V57TrustGuard.generate_keypair()
    {attacker_pub, _attacker_priv} = V57TrustGuard.generate_keypair()

    assert {:ok, _} = WebRtcSignaling.join_room(sig, "sec-room", "alice", alice_pub, self())

    assert {:error, :peer_identity_conflict} =
             WebRtcSignaling.join_room(sig, "sec-room", "alice", attacker_pub, self())
  end

  defp post(token, path, body, headers \\ []) do
    request = conn(:post, path, Jason.encode!(body))

    Enum.reduce(
      [{"content-type", "application/json"}, {"authorization", "Bearer " <> token} | headers],
      request,
      fn {name, value}, acc -> put_req_header(acc, name, value) end
    )
    |> Router.call([])
  end

  defp get(token, path) do
    conn(:get, path)
    |> put_req_header("authorization", "Bearer " <> token)
    |> Router.call([])
  end

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
  defp restore_app(key, nil), do: Application.delete_env(:frontier_doc, key)
  defp restore_app(key, value), do: Application.put_env(:frontier_doc, key, value)
end
