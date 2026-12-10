defmodule FrontierDoc.Web.SecurityAudit20261210RegressionTest do
  @moduledoc """
  Негативные регрессии security-спринта 2026-12-10 без тега `security_audit_red`:
  scope/idempotency body mismatch и memory cap, S01 client headers, XFF quota,
  WebRTC sender binding. Проверяют корневые причины, а не только 5 RED-кейсов.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2, conn: 3]
  import Plug.Conn, only: [put_req_header: 3]

  alias FrontierDoc.Messages
  alias FrontierDoc.Security.V57TrustGuard
  alias FrontierDoc.Web.{ClientIp, IdempotencyPlug, Router, S01S16Store, SecurityIdentity}
  alias FrontierDoc.WebRtcSignaling

  @alice_token "reg-alice-token"
  @bob_token "reg-bob-token"
  @ghost_token "reg-ghost-token"

  setup do
    prev_tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    prev_required = Application.get_env(:frontier_doc, :require_api_auth)
    prev_anon = Application.get_env(:frontier_doc, :allow_anonymous_api)
    prev_proxies = Application.get_env(:frontier_doc, :trusted_proxies)

    System.put_env(
      "FRONTIERDOC_API_TOKENS",
      "#{@alice_token}:tester:alice,#{@bob_token}:tester:bob,#{@ghost_token}:ghost:ghost"
    )

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    Application.delete_env(:frontier_doc, :trusted_proxies)
    IdempotencyPlug.clear_cache()

    if Process.whereis(Messages) do
      :ets.delete_all_objects(:frontier_doc_messages_store)
    else
      {:ok, _} = Messages.start_link()
    end

    on_exit(fn ->
      IdempotencyPlug.clear_cache()
      :ets.delete_all_objects(:frontier_doc_messages_store)
      restore_env("FRONTIERDOC_API_TOKENS", prev_tokens)
      restore_app(:require_api_auth, prev_required)
      restore_app(:allow_anonymous_api, prev_anon)
      restore_app(:trusted_proxies, prev_proxies)
    end)

    :ok
  end

  defmodule IdempotentRouter do
    use Plug.Router
    plug(IdempotencyPlug, ttl_sec: 3600, max_entries: 3)
    plug(:match)
    plug(:dispatch)

    post "/api/mutation" do
      count = Agent.get_and_update(:idem_reg_counter, fn n -> {n + 1, n + 1} end)
      send_resp(conn, 200, ~s({"seq":#{count}}))
    end
  end

  test "SEC-IDEM-01: тот же ключ и subject, но другое тело — не replay" do
    key = "reg-body-mismatch-key"

    first =
      post(
        @alice_token,
        "/api/messages/send",
        %{
          "from" => "alice",
          "to" => "bob",
          "subject" => "one",
          "body" => "FIRST-BODY-MARKER"
        },
        [{"x-idempotency-key", key}]
      )

    second =
      post(
        @alice_token,
        "/api/messages/send",
        %{
          "from" => "alice",
          "to" => "bob",
          "subject" => "two",
          "body" => "SECOND-BODY-MARKER"
        },
        [{"x-idempotency-key", key}]
      )

    assert first.status == 201
    assert second.status == 201
    assert Plug.Conn.get_resp_header(second, "x-idempotency-replayed") == []
    assert second.resp_body =~ "SECOND-BODY-MARKER"
    refute second.resp_body =~ "FIRST-BODY-MARKER"
  end

  test "SEC-IDEM-01: жёсткий LRU cap вытесняет oldest запись задолго до TTL" do
    start_supervised!(%{id: :idem_reg_counter, start: {Agent, :start_link, [fn -> 0 end, [name: :idem_reg_counter]]}})
    IdempotencyPlug.clear_cache()

    for key <- ["reg-lru-k1", "reg-lru-k2", "reg-lru-k3"] do
      response =
        conn(:post, "/api/mutation", "")
        |> put_req_header("x-idempotency-key", key)
        |> IdempotentRouter.call(IdempotentRouter.init([]))

      assert Plug.Conn.get_resp_header(response, "x-idempotency-replayed") == []
    end

    evicted =
      conn(:post, "/api/mutation", "")
      |> put_req_header("x-idempotency-key", "reg-lru-k1")
      |> IdempotentRouter.call(IdempotentRouter.init([]))

    assert evicted.resp_body == ~s({"seq":4})
    assert Plug.Conn.get_resp_header(evicted, "x-idempotency-replayed") == []

    kept =
      conn(:post, "/api/mutation", "")
      |> put_req_header("x-idempotency-key", "reg-lru-k3")
      |> IdempotentRouter.call(IdempotentRouter.init([]))

    assert Plug.Conn.get_resp_header(kept, "x-idempotency-replayed") == ["true"]
  end

  test "S01-AUTHZ: X-Actor/X-Mandate не дают роль или мандат" do
    doc_id = "REG-S01-#{System.unique_integer([:positive])}"
    %{"doc_id" => ^doc_id} = S01S16Store.put_doc(%{"doc_id" => doc_id, "status" => "draft", "title" => "регрессия"})

    denied =
      conn(:get, "/api/s01/documents/#{doc_id}")
      |> put_req_header("authorization", "Bearer " <> @alice_token)
      |> put_req_header("x-actor", "owner")
      |> put_req_header("x-mandate", "1")
      |> Router.call([])

    assert denied.status == 404

    tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    System.put_env("FRONTIERDOC_API_TOKENS", tokens <> ",reg-mandate-token:tester:alice:1")

    allowed =
      conn(:get, "/api/s01/documents/#{doc_id}")
      |> put_req_header("authorization", "Bearer reg-mandate-token")
      |> Router.call([])

    assert allowed.status == 200
  end

  test "XFF-QUOTA: без доверенного proxy X-Forwarded-For игнорируется" do
    spoofed =
      conn(:get, "/healthz")
      |> put_req_header("x-forwarded-for", "203.0.113.77")

    assert ClientIp.resolve(spoofed) == "127.0.0.1"

    Application.put_env(:frontier_doc, :trusted_proxies, ["127.0.0.1/32"])
    assert ClientIp.resolve(spoofed) == "203.0.113.77"

    invalid =
      conn(:get, "/healthz")
      |> put_req_header("x-forwarded-for", "not-an-ip")

    assert ClientIp.resolve(invalid) == "127.0.0.1"
  end

  test "SEC-RTC-01: relay сверяет sender с authenticated Subject" do
    sig = start_supervised!({WebRtcSignaling, name: :"reg_rtc_#{System.unique_integer([:positive])}"})
    {alice_pub, alice_priv} = V57TrustGuard.generate_keypair()
    {bob_pub, bob_priv} = V57TrustGuard.generate_keypair()

    assert {:ok, _} = WebRtcSignaling.join_room(sig, "reg-room", "alice", alice_pub, self(), "alice")
    assert {:ok, _} = WebRtcSignaling.join_room(sig, "reg-room", "bob", bob_pub, self(), "bob")

    now = 1_800_000_000

    envelope =
      %{
        room_id: "reg-room",
        sender_id: "alice",
        sdp_type: "offer",
        nonce: "reg-nonce-1",
        expires_at: now + 120,
        sdp: "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n"
      }
      |> V57TrustGuard.sign_sdp_envelope(bob_priv)

    assert {:deny, :sender_identity_mismatch} =
             WebRtcSignaling.relay_sdp_authenticated(sig, envelope, "bob", "alice", now)

    # Тот же подписанный конверт от его законного владельца проходит.
    own = %{envelope | nonce: "reg-nonce-2"} |> V57TrustGuard.sign_sdp_envelope(alice_priv)
    assert {:ok, _} = WebRtcSignaling.relay_sdp_authenticated(sig, own, "alice", "bob", now)

    # Reconnect с тем же pubkey не ломает привязку.
    assert {:ok, _} = WebRtcSignaling.join_room(sig, "reg-room", "alice", alice_pub, self(), "alice")
  end

  test "SEC-RBAC-01: неизвестная роль не получает доменную (fail-closed)" do
    assert {:error, :domain_role_unmapped} = SecurityIdentity.domain_role_for("ghost")

    # В демо-контуре роль задаётся только серверным whitelist; неизвестная
    # роль не подменяется на caesar/gallia, а даёт 403 DOMAIN_ROLE_UNMAPPED.
    Application.put_env(:frontier_doc, :allow_anonymous_api, true)
    Application.put_env(:frontier_doc, :require_api_auth, false)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :allow_anonymous_api, false)
      Application.put_env(:frontier_doc, :require_api_auth, true)
    end)

    response =
      conn(
        :post,
        "/api/dispatch",
        Jason.encode!(%{
          "doc_id" => "REG-UNMAPPED-#{System.unique_integer([:positive])}",
          "role_id" => "super_caesar",
          "amount_sesterces" => 100_000
        })
      )
      |> put_req_header("content-type", "application/json")
      |> Router.call([])

    assert response.status == 403
    assert Jason.decode!(response.resp_body)["code"] == "DOMAIN_ROLE_UNMAPPED"
  end

  test "SEC-MSG-01: токен без participant claim fail-closed" do
    tokens = System.get_env("FRONTIERDOC_API_TOKENS")
    System.put_env("FRONTIERDOC_API_TOKENS", tokens <> ",reg-no-subject:tester")

    response =
      post("reg-no-subject", "/api/messages/send", %{
        "from" => "alice",
        "to" => "bob",
        "subject" => "x",
        "body" => "y"
      })

    assert response.status == 403
    assert Jason.decode!(response.resp_body)["error"] == "participant_unmapped"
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

  defp restore_env(name, nil), do: System.delete_env(name)
  defp restore_env(name, value), do: System.put_env(name, value)
  defp restore_app(key, nil), do: Application.delete_env(:frontier_doc, key)
  defp restore_app(key, value), do: Application.put_env(:frontier_doc, key, value)
end
