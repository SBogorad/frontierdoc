defmodule FrontierDoc.Security.InteropBusRefereeTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Security.InteropBusReferee

  @head String.duplicate("b", 64)
  @gate_hash String.duplicate("a", 64)
  @owner_pub_raw "owner_ed25519_pub_fixture"
  @owner_pub Base.encode64(@owner_pub_raw)
  @owner_fp :crypto.hash(:sha256, @owner_pub_raw) |> Base.encode16(case: :lower)
  @aegis_pub_raw "aegis_ed25519_pub_fixture"
  @aegis_pub Base.encode64(@aegis_pub_raw)
  @aegis_fp :crypto.hash(:sha256, @aegis_pub_raw) |> Base.encode16(case: :lower)
  @bridge_pub_raw "bridge_ed25519_pub_fixture"
  @bridge_pub Base.encode64(@bridge_pub_raw)
  @bridge_fp :crypto.hash(:sha256, @bridge_pub_raw) |> Base.encode16(case: :lower)

  test "GREEN: verified owner decision, signed acceptance, and independent objection card pass" do
    {:ok, owner} =
      InteropBusReferee.verify_actor(%{
        now_unix_sec: 1_796_000_000,
        request_unix_sec: 1_796_000_005,
        key_registry_available: true,
        actor_id: "owner",
        signature_valid: true,
        ed25519_pub_b64: @owner_pub,
        fingerprint_sha256: @owner_fp,
        key_status: "active",
        key_role: "owner",
        bridge_only: false
      })

    assert owner.trust_level == :human_verified

    assert {:ok, :accepted} =
             InteropBusReferee.validate_event(
               %{
                 stream: :project_governance,
                 kind: :decision,
                 actor_id: "owner",
                 base_state_hash: @head,
                 payload: %{card_id: "DEC-001", choice: "opt_compensating_entry"}
               },
               owner,
               %{},
               @head
             )

    {:ok, aegis} =
      InteropBusReferee.verify_actor(%{
        now_unix_sec: 1_796_000_000,
        request_unix_sec: 1_796_000_000,
        key_registry_available: true,
        actor_id: "aegis",
        signature_valid: true,
        ed25519_pub_b64: @aegis_pub,
        fingerprint_sha256: @aegis_fp,
        key_status: "active",
        key_role: "auditor",
        bridge_only: false
      })

    assert {:ok, :accepted} =
             InteropBusReferee.validate_event(
               %{
                 stream: :project_governance,
                 kind: :acceptance,
                 actor_id: "aegis",
                 base_state_hash: @head,
                 payload: %{author_id: "zed", gate_output_sha256: @gate_hash, checked: 13, total: 13}
               },
               aegis,
               %{},
               @head
             )

    assert {:ok, :accepted} =
             InteropBusReferee.validate_decision_card(%{
               proposal_author_id: "orca",
               objection_author_id: "aegis",
               strongest_objection: "Перезапись seq=1 нарушит проверяемость корня Меркла.",
               options: [%{id: "a"}, %{id: "b"}],
               default_safe_action: "reject"
             })
  end

  test "RED mutations: Oma #553/#564, Hermes #562 (X-Timestamp + BUS-06), Laplace BUS-04, REF-05..09" do
    # M1 (Hermes #562): stale timestamp rejected BEFORE key registry
    assert {:error, :timestamp_out_of_window} =
             InteropBusReferee.verify_actor(%{
               now_unix_sec: 1_796_000_100,
               request_unix_sec: 1_796_000_000,
               key_registry_available: false
             })

    # M2 (Oma #553): unavailable key registry -> fail-closed
    assert {:error, :key_registry_unavailable} =
             InteropBusReferee.verify_actor(%{
               now_unix_sec: 1_796_000_000,
               request_unix_sec: 1_796_000_000,
               key_registry_available: false
             })

    # M3 (BUS-06): fingerprint mismatch rejected
    assert {:error, :bus06_fingerprint_mismatch} =
             InteropBusReferee.verify_actor(%{
               now_unix_sec: 1_796_000_000,
               request_unix_sec: 1_796_000_000,
               key_registry_available: true,
               actor_id: "aegis",
               signature_valid: true,
               ed25519_pub_b64: @aegis_pub,
               fingerprint_sha256: String.duplicate("0", 64),
               key_status: "active"
             })

    # M4 (#567): bridge_only forced to browser_unsigned -> cannot decide or accept
    {:ok, bridge} =
      InteropBusReferee.verify_actor(%{
        now_unix_sec: 1_796_000_000,
        request_unix_sec: 1_796_000_000,
        key_registry_available: true,
        actor_id: "orca-bridge",
        signature_valid: true,
        ed25519_pub_b64: @bridge_pub,
        fingerprint_sha256: @bridge_fp,
        key_status: "active",
        key_role: "owner",
        bridge_only: true
      })

    assert bridge.trust_level == :browser_unsigned

    assert {:error, errs} =
             InteropBusReferee.validate_event(
               %{
                 stream: :project_governance,
                 kind: :decision,
                 actor_id: "orca-bridge",
                 trust_level: :human_verified,
                 base_state_hash: @head,
                 payload: %{}
               },
               bridge,
               %{},
               @head
             )

    assert "FORBIDDEN_CLIENT_TRUST_LEVEL" in errs
    assert "REF-07:SIGNATORY_NOT_HUMAN" in errs

    # M5 (BUS-04): stale base_state_hash rejected
    assert {:error, errs} =
             InteropBusReferee.validate_event(
               %{
                 stream: :project_governance,
                 kind: :question,
                 actor_id: "orca-bridge",
                 base_state_hash: String.duplicate("9", 64),
                 payload: %{}
               },
               bridge,
               %{},
               @head
             )

    assert "BUS-04:STALE_STATE_CONFLICT" in errs

    # M6 (Oma #553): self-authored objection rejected
    assert {:error, errs} =
             InteropBusReferee.validate_decision_card(%{
               proposal_author_id: "orca",
               objection_author_id: "orca",
               strongest_objection: "Формальное возражение самому себе.",
               options: [%{id: "a"}, %{id: "b"}],
               default_safe_action: "reject"
             })

    assert "SELF_AUTHORED_OR_MISSING_OBJECTION_AUTHOR" in errs
  end
end
