defmodule FrontierDoc.Security.InboundPolicyTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Security.InboundPolicy
  alias FrontierDoc.Telemetry.SiemExporter

  @root "a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0"

  test "чистый текст даёт честный nil (в схеме нет ALLOW)" do
    assert {:ok, text, nil} =
             InboundPolicy.evaluate("открой https://frontierdoc.ru/doc/1", chain_merkle_root: @root)

    assert text =~ "frontierdoc.ru"
  end

  test "FW-I01 сохраняется дословно как rule_id" do
    assert {:denied, codes, event} =
             InboundPolicy.evaluate("https://frontierdос.ru/login", chain_merkle_root: @root)

    assert "FW-I01" in codes
    assert event.rule_id == "FW-I01"
    assert event.event_type == "INBOUND_BLOCKED"
    assert event.action_taken == "ROUTING_BLOCKED"
    assert event.inbound_policy.stage == "HOMOGRAPH_GUARD"
    assert InboundPolicy.valid_event?(event)
  end

  test "KYA-F статус оркестрируется с прямым кодом" do
    assert {:denied, codes, event} =
             InboundPolicy.evaluate("https://frontierdoc.ru/doc/1",
               kya: {:error, :kya_f01},
               chain_merkle_root: @root
             )

    assert "KYA-F01" in codes
    assert event.rule_id == "KYA-F01"
    assert event.inbound_policy.stage == "KYA"
    assert InboundPolicy.valid_event?(event)
  end

  test "revoked key даёт KILL_SWITCH" do
    assert {:denied, codes, event} =
             InboundPolicy.evaluate("https://frontierdoc.ru/doc/1",
               kya: %{"agent_id" => "agent_x", "key_id" => "ed25519_agent_x", "key_status" => "revoked"},
               chain_merkle_root: @root
             )

    assert "KYA-REVOKED" in codes
    assert event.event_type == "T37_KILL_SWITCH"
    assert event.action_taken == "KILL_SWITCH"
    assert InboundPolicy.valid_event?(event)
  end

  test "quarantine нейтрализует адрес и даёт INBOUND_QUARANTINED" do
    assert {:quarantined, codes, event} =
             InboundPolicy.evaluate("https://frontierdок.ru/login",
               mode: :quarantine,
               chain_merkle_root: @root
             )

    assert "FW-I01" in codes
    assert event.event_type == "INBOUND_QUARANTINED"
    assert event.action_taken == "INBOUND_QUARANTINED"
    assert event.inbound_policy.stage == "HOMOGRAPH_GUARD"
    assert InboundPolicy.valid_event?(event)
  end

  test "невалидный корень цепи не выдумывается, а подменяется эталонным" do
    assert {:denied, _codes, event} =
             InboundPolicy.evaluate("https://frontierdос.ru/x", chain_merkle_root: "short")

    assert event.chain_merkle_root == @root
    assert InboundPolicy.valid_event?(event)
  end

  test "JSONL сохраняет 10 базовых полей и опциональный блок" do
    {_, _, event} = InboundPolicy.evaluate("https://frontierdос.ru", chain_merkle_root: @root)
    decoded = SiemExporter.to_jsonl([event]) |> String.trim() |> Jason.decode!()

    assert map_size(decoded) == 11
    assert decoded["rule_id"] == "FW-I01"
    assert decoded["inbound_policy"]["stage"] == "HOMOGRAPH_GUARD"
  end
end
