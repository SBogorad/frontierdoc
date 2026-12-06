defmodule FrontierDoc.Governance.BusInvariantsTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Governance.BusInvariants

  @now 1_796_170_000
  @sha64 String.duplicate("a", 64)

  defp gen_actor(actor_id, role, bridge_only \\ false) do
    {pub, priv} = :crypto.generate_key(:eddsa, :ed25519)
    pub_b64 = Base.encode64(pub)
    {:ok, fp} = BusInvariants.compute_key_fingerprint(pub_b64)

    rec = %{
      actor_id: actor_id,
      role: role,
      ed25519_pub_b64: pub_b64,
      fingerprint_sha256: fp,
      status: :active,
      expires_at_utc: @now + 86_400,
      bridge_only: bridge_only
    }

    {rec, priv}
  end

  defp sign_env(rec, priv, ts \\ @now, nonce \\ "nonce-12345678") do
    env = %{
      method: "POST",
      path: "/api/bus/events",
      actor_id: rec.actor_id,
      key_fingerprint: rec.fingerprint_sha256,
      timestamp_utc: ts,
      nonce: nonce,
      body_sha256: @sha64,
      signature_b64: ""
    }

    sig = :crypto.sign(:eddsa, :none, BusInvariants.canonical_signing_string(env), [priv, :ed25519])
    %{env | signature_b64: Base.encode64(sig)}
  end

  test "BUS-01: blocks self-approval (MCP_SOD_CONFLICT) and allows independent signed reviewer" do
    actor = %{actor_id: "hermes", trust_level: :signed_key, key_fingerprint: @sha64, bridge_only: false}
    self_ev = %{event_id: "e1", kind: :acceptance, idempotency_key: "k1", subject_author_id: "hermes"}
    peer_ev = %{event_id: "e2", kind: :acceptance, idempotency_key: "k2", subject_author_id: "laplace"}
    assert {:error, :mcp_sod_conflict} = BusInvariants.check_bus_01_sod(actor, self_ev)
    assert :ok = BusInvariants.check_bus_01_sod(actor, peer_ev)
  end

  test "BUS-02: only human_verified non-bridge can emit :decision" do
    human = %{actor_id: "owner", trust_level: :human_verified, key_fingerprint: @sha64, bridge_only: false}
    agent = %{actor_id: "hermes", trust_level: :signed_key, key_fingerprint: @sha64, bridge_only: false}
    bridge = %{actor_id: "orca-bridge", trust_level: :browser_unsigned, key_fingerprint: @sha64, bridge_only: true}
    ev = %{event_id: "d1", kind: :decision, idempotency_key: "kd1"}
    assert :ok = BusInvariants.check_bus_02_human_decision(human, ev)
    assert {:error, :signatory_not_human} = BusInvariants.check_bus_02_human_decision(agent, ev)
    assert {:error, :signatory_not_human} = BusInvariants.check_bus_02_human_decision(bridge, ev)
  end

  test "BUS-03: stale base_state_hash or overlapping active claim returns :stale_state_conflict" do
    claims = [%{actor_id: "hermes", path: "lib/a.ex", status: :open, expires_at_utc: @now + 600}]

    stale = %{
      event_id: "c1",
      kind: :claim,
      idempotency_key: "kc1",
      subject_author_id: "zed",
      base_state_hash: "old",
      claim_paths: ["lib/b.ex"]
    }

    conflict = %{
      event_id: "c2",
      kind: :claim,
      idempotency_key: "kc2",
      subject_author_id: "zed",
      base_state_hash: "head",
      claim_paths: ["lib/a.ex"]
    }

    ok_ev = %{
      event_id: "c3",
      kind: :claim,
      idempotency_key: "kc3",
      subject_author_id: "zed",
      base_state_hash: "head",
      claim_paths: ["lib/b.ex"]
    }

    assert {:error, :stale_state_conflict} = BusInvariants.check_bus_03_exclusive_claim(stale, claims, "head", @now)
    assert {:error, :stale_state_conflict} = BusInvariants.check_bus_03_exclusive_claim(conflict, claims, "head", @now)
    assert :ok = BusInvariants.check_bus_03_exclusive_claim(ok_ev, claims, "head", @now)
  end

  test "BUS-04: acceptance requires checked == total > 0, exit_code 0, mutation_red_verified true" do
    good = %{
      event_id: "a1",
      kind: :acceptance,
      idempotency_key: "ka1",
      gate_result: %{
        modules_checked: 13,
        modules_total: 13,
        exit_code: 0,
        mutation_red_verified: true,
        gate_bundle_sha256: @sha64
      }
    }

    no_mut = put_in(good, [:gate_result, :mutation_red_verified], false)
    partial = put_in(good, [:gate_result, :modules_checked], 12)
    assert :ok = BusInvariants.check_bus_04_gate_backed_acceptance(good)
    assert {:error, :engine_incomplete} = BusInvariants.check_bus_04_gate_backed_acceptance(no_mut)
    assert {:error, :engine_incomplete} = BusInvariants.check_bus_04_gate_backed_acceptance(partial)
  end

  test "BUS-05: mirror reconciliation detects count or merkle drift" do
    snap = %{count: 10, merkle_root: @sha64, applied_delta_ids_canonical: "d1,d2"}
    drifted = %{snap | merkle_root: String.duplicate("b", 64)}
    assert :ok = BusInvariants.check_bus_05_mirror_reconcile(snap, snap)

    assert {:error, {:mirror_drift_incident, %{merkle_match: false}}} =
             BusInvariants.check_bus_05_mirror_reconcile(snap, drifted)
  end

  test "BUS-06: checks timestamp BEFORE key registry (prevents oracle) and fails closed on 503" do
    {rec, priv} = gen_actor("hermes", :local_agent)
    stale_env = sign_env(rec, priv, @now - 120)
    # Registry is :unavailable, yet stale timestamp MUST fail first!
    assert {:error, :timestamp_out_of_window} =
             BusInvariants.check_bus_06_auth_envelope(stale_env, {:error, :unavailable}, @now, MapSet.new())

    fresh_env = sign_env(rec, priv, @now)

    assert {:error, :key_registry_unavailable} =
             BusInvariants.check_bus_06_auth_envelope(fresh_env, {:error, :unavailable}, @now, MapSet.new())
  end

  test "BUS-06: detects spoofed fingerprint_sha256 and forces bridge_only to :browser_unsigned" do
    {rec, priv} = gen_actor("hermes", :local_agent)
    spoofed_rec = %{rec | fingerprint_sha256: String.duplicate("f", 64)}
    env = %{sign_env(rec, priv) | key_fingerprint: String.duplicate("f", 64)}

    assert {:error, :key_fingerprint_mismatch} =
             BusInvariants.check_bus_06_auth_envelope(env, {:ok, %{"hermes" => spoofed_rec}}, @now, MapSet.new())

    {bridge_rec, bridge_priv} = gen_actor("orca-bridge", :bridge, true)
    bridge_env = sign_env(bridge_rec, bridge_priv)

    assert {:ok, %{trust_level: :browser_unsigned, bridge_only: true}} =
             BusInvariants.check_bus_06_auth_envelope(
               bridge_env,
               {:ok, %{"orca-bridge" => bridge_rec}},
               @now,
               MapSet.new()
             )
  end

  test "REF-09: rejects events targeting legal WAL stream and emits :project_governance siem_event_v1" do
    actor = %{actor_id: "owner", trust_level: :human_verified, key_fingerprint: @sha64, bridge_only: false}
    bad_stream = %{event_id: "e9", kind: :decision, idempotency_key: "k9", stream: :legal_wal}
    good_ev = %{event_id: "e10", kind: :decision, idempotency_key: "k10", stream: :project_governance}
    assert {:error, :invalid_governance_stream} = BusInvariants.evaluate_event(actor, bad_stream, [], "h", @now)

    assert {:ok, %{schema: :siem_event_v1, subtype: :interop_event_v1, stream: :project_governance}} =
             BusInvariants.evaluate_event(actor, good_ev, [], "h", @now)
  end
end
