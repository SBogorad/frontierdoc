defmodule FrontierDoc.V57DogfoodingAndSignalingTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.DogfoodingHub
  alias FrontierDoc.WebRtcSignaling
  alias FrontierDoc.Security.V57TrustGuard

  setup do
    hub = start_supervised!({DogfoodingHub, name: :"hub_#{System.unique_integer([:positive])}"})
    sig = start_supervised!({WebRtcSignaling, name: :"sig_#{System.unique_integer([:positive])}"})
    {:ok, hub: hub, sig: sig}
  end

  test "SD-06: Реестр документации поддерживает статусы и запрещает возврат из архива на месте", %{hub: hub} do
    assert {:ok, doc} =
             DogfoodingHub.register_document(hub, %{
               doc_id: "DOC-57",
               title: "Регламент вехи v57.0.0",
               version: "57.0.0",
               status: :in_review
             })

    assert doc.status_label == "На обсуждении"
    assert {:ok, active_doc} = DogfoodingHub.transition_status(hub, "DOC-57", :active)
    assert active_doc.status_label == "Действует"
    assert {:ok, arch_doc} = DogfoodingHub.transition_status(hub, "DOC-57", :archived)
    assert arch_doc.status_label == "Архив"
    assert {:error, :invalid_status_transition} = DogfoodingHub.transition_status(hub, "DOC-57", :active)
  end

  test "SD-05: Ветка обсуждений подставляет author_kind строго из токена и рассылает SSE-событие", %{hub: hub} do
    :ok = DogfoodingHub.subscribe(hub, self())

    # ИИ-агент пытается подставить author_kind: "human" в теле запроса — сервер обязан игнорировать
    verified_ai = %{role: "laplace", actor_kind: :ai_agent}

    assert {:ok, comment} =
             DogfoodingHub.add_comment(hub, verified_ai, %{
               doc_id: "DOC-57",
               author_kind: "human",
               text: "Проверка инвариантов v57 пройдена"
             })

    assert comment.author_kind == "ai_agent"
    assert comment.author_role == "laplace"
    assert_receive {:dogfooding_event, :comment_added, ^comment}

    assert [^comment] = DogfoodingHub.list_comments(hub, "DOC-57")
  end

  test "Пульт самопроверки очищает Bearer-токены, IP и лишние поля через V57TrustGuard", %{hub: hub} do
    assert {:ok, clean} =
             DogfoodingHub.submit_diagnostic(hub, %{
               app_version: "57.0.0",
               screen: "webrtc",
               error_code: "ICE_FAIL Bearer secret_token_123 from 192.168.1.15",
               salary: 999_999
             })

    assert clean.app_version == "57.0.0"
    refute Map.has_key?(clean, :salary)
    assert String.contains?(clean.error_code, "Bearer [REDACTED]")
    assert String.contains?(clean.error_code, "[IP_REDACTED]")
  end

  test "SD-01 и SD-02: WebRTC-сигналинг пропускает валидный Ed25519 SDP и блокирует подмену, TTL и replay", %{
    sig: sig
  } do
    {pub_a, priv_a} = V57TrustGuard.generate_keypair()
    {pub_b, _priv_b} = V57TrustGuard.generate_keypair()

    assert {:ok, join_a} = WebRtcSignaling.join_room(sig, "room-1", "alice", pub_a, self())
    assert join_a.security_badge.e2ee == true
    assert {:ok, join_b} = WebRtcSignaling.join_room(sig, "room-1", "bob", pub_b, self())
    assert join_b.safety_codes["alice"] == V57TrustGuard.safety_code(pub_a, pub_b)

    now = 1_800_000_000

    valid_env =
      %{
        room_id: "room-1",
        sender_id: "alice",
        sdp_type: "offer",
        nonce: "n-001",
        expires_at: now + 120,
        sdp: "v=0\r\no=- 1 2 IN IP4 127.0.0.1\r\n"
      }
      |> V57TrustGuard.sign_sdp_envelope(priv_a)

    assert {:ok, %{delivered_to: ["bob"], verified: true}} =
             WebRtcSignaling.relay_sdp(sig, valid_env, "bob", now)

    assert_receive {:webrtc_signal, :sdp, ^valid_env}

    # Replay того же nonce — отказ
    assert {:deny, :replay_nonce} = WebRtcSignaling.relay_sdp(sig, valid_env, "bob", now)

    # Подмена 1 байта в SDP с новым nonce — отказ Ed25519
    tampered = %{valid_env | nonce: "n-002", sdp: valid_env.sdp <> "x"}
    assert {:deny, :invalid_sdp_signature} = WebRtcSignaling.relay_sdp(sig, tampered, "bob", now)

    # Просроченный TTL — отказ
    expired =
      %{valid_env | nonce: "n-003", expires_at: now - 10}
      |> Map.delete(:signature_b64)
      |> V57TrustGuard.sign_sdp_envelope(priv_a)

    assert {:deny, :sdp_expired} = WebRtcSignaling.relay_sdp(sig, expired, "bob", now)
  end

  test "SD-03: P2P Mesh-комната жёстко ограничивает число участников до 5", %{sig: sig} do
    for i <- 1..5 do
      {pub, _priv} = V57TrustGuard.generate_keypair()
      assert {:ok, _} = WebRtcSignaling.join_room(sig, "mesh-cap", "peer-#{i}", pub, self())
    end

    {pub6, _priv6} = V57TrustGuard.generate_keypair()
    assert {:deny, :room_full} = WebRtcSignaling.join_room(sig, "mesh-cap", "peer-6", pub6, self())
  end
end
