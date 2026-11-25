defmodule FrontierDoc.Security.V57TrustGuardTest do
  use ExUnit.Case, async: true
  alias FrontierDoc.Security.V57TrustGuard

  test "Ed25519 SDP signing verifies intact offer and rejects 1-byte tamper or expiry" do
    {pub, priv} = V57TrustGuard.generate_keypair()
    now = 1_800_000_000

    env = %{
      room_id: "room-57",
      sender_id: "peer-a",
      sdp_type: "offer",
      nonce: "n-123",
      expires_at: now + 60,
      sdp: "v=0\r\na=fingerprint:sha-256 AA:BB"
    }

    signed = V57TrustGuard.sign_sdp_envelope(env, priv)
    assert {:allow, :sdp_verified} = V57TrustGuard.verify_sdp_envelope(signed, pub, now)

    tampered = Map.put(signed, :sdp, "v=0\r\na=fingerprint:sha-256 AA:BC")
    assert {:deny, :invalid_sdp_signature} = V57TrustGuard.verify_sdp_envelope(tampered, pub, now)

    assert {:deny, :sdp_expired} = V57TrustGuard.verify_sdp_envelope(signed, pub, now + 120)
  end

  test "safety_code is symmetric for both peers" do
    {pub_a, _} = V57TrustGuard.generate_keypair()
    {pub_b, _} = V57TrustGuard.generate_keypair()
    code1 = V57TrustGuard.safety_code(pub_a, pub_b)
    code2 = V57TrustGuard.safety_code(pub_b, pub_a)
    assert code1 == code2
    assert String.length(code1) == 6
  end

  test "transport_security_badge distinguishes P2P E2EE from plain SFU" do
    p2p = V57TrustGuard.transport_security_badge("p2p_mesh")
    assert p2p.e2ee == true

    sfu_plain = V57TrustGuard.transport_security_badge("sfu", %{sframe_enabled: false})
    assert sfu_plain.e2ee == false
    assert sfu_plain.label == "SFU (шифрование до узла)"

    sfu_sframe = V57TrustGuard.transport_security_badge("sfu", %{sframe_enabled: true})
    assert sfu_sframe.e2ee == true
  end

  test "sanitize_diagnostics drops unknown fields and redacts tokens and IPs" do
    raw = %{
      "app_version" => "57.0.0",
      "error_code" => "Bearer secret123 on 192.168.1.50",
      "authorization" => "Bearer topsecret",
      "phone" => "+79001112233"
    }

    clean = V57TrustGuard.sanitize_diagnostics(raw)
    assert clean.app_version == "57.0.0"
    assert clean.error_code == "Bearer [REDACTED] on [IP_REDACTED]"
    refute Map.has_key?(clean, :authorization)
    refute Map.has_key?(clean, :phone)
  end

  test "build_comment_record enforces server-side author_kind ignoring spoofed body" do
    verified = %{role: "agent_zed", actor_kind: :ai_agent}
    spoofed = %{"doc_id" => "doc-1", "author_kind" => "human", "text" => "Готово"}

    assert {:ok, rec} = V57TrustGuard.build_comment_record(verified, spoofed)
    assert rec.author_kind == "ai_agent"
    assert rec.author_role == "agent_zed"
  end
end
