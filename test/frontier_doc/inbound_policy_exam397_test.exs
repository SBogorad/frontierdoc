defmodule FrontierDoc.Security.InboundPolicyExam397Test do
  use ExUnit.Case, async: true

  alias FrontierDoc.Security.InboundPolicy
  alias FrontierDoc.Telemetry.SiemExporter

  @fixture Path.join([__DIR__, "..", "fixtures", "inbound_policy_combined_6_cases.json"])
  @root "a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0"

  defp cases do
    @fixture
    |> File.read!()
    |> Jason.decode!()
    |> Map.fetch!("cases")
  end

  defp case_by(id), do: Enum.find(cases(), &(&1["case_id"] == id))

  defp timestamp_for(iso) do
    {:ok, dt, _} = DateTime.from_iso8601(iso)
    DateTime.to_unix(dt, :millisecond)
  end

  defp evaluate_case(%{"input" => input} = data) do
    kya = Map.get(input, "kya", %{})
    expected_ref = get_in(data, ["expected_siem_event", "source_ref"]) || "inbound:policy"

    InboundPolicy.evaluate(Map.get(input, "payload_text", ""),
      kya: kya,
      mode: String.to_atom(Map.get(input, "mode", "block")),
      source_ref: expected_ref,
      chain_merkle_root: @root,
      timestamp_ms: timestamp_for("2026-11-28T12:00:00Z")
    )
  end

  # ONE case helper: проверяет точное совпадение всех полей события с эталоном №397.
  defp assert_case(id, expected_overrides \\ %{}) do
    data = case_by(id)
    expected = data["expected_siem_event"]
    {_result, _codes, event} = evaluate_case(data)

    check = fn field ->
      want = Map.get(expected, Atom.to_string(field))

      assert Map.get(event, field) == want,
             "#{id}: поле #{field}: #{inspect(Map.get(event, field))} != #{inspect(want)}"
    end

    Enum.each(
      [
        :schema_version,
        :severity,
        :event_type,
        :rule_id,
        :agent_id,
        :key_id,
        :action_taken,
        :chain_merkle_root
      ],
      check
    )

    want_ip = Map.get(expected, "inbound_policy")

    assert Map.new(event.inbound_policy, fn {k, v} -> {Atom.to_string(k), v} end) == want_ip,
           "#{id}: inbound_policy: #{inspect(event.inbound_policy)} != #{inspect(want_ip)}"

    assert Map.has_key?(event, :source_ref)
    assert InboundPolicy.valid_event?(event)

    case Map.get(data, "input", %{}) |> Map.get("expected_sanitized_marker") do
      nil -> :ok
      marker -> assert event.inbound_policy.stage == "HOMOGRAPH_GUARD" and marker == "[BLOCKED_HOMOGRAPH:FW-I01]"
    end

    Enum.each(expected_overrides, fn {k, v} -> assert Map.get(event, k) == v end)
    event
  end

  test "EXAM-INB-01: retired KYA + FW-I01 — приоритет KYA-RETIRED" do
    event = assert_case("EXAM-INB-01")
    assert event.rule_id == "KYA-RETIRED"
    assert event.inbound_policy.secondary_codes == ["FW-I01"]
    assert event.inbound_policy.stage == "COMBINED"
  end

  test "EXAM-INB-02: revoked KYA + ASI06-03 + INJ-F02 — KILL_SWITCH" do
    event = assert_case("EXAM-INB-02")
    assert event.rule_id == "KYA-REVOKED"
    assert event.event_type == "T37_KILL_SWITCH"
    assert event.action_taken == "KILL_SWITCH"
    assert event.inbound_policy.secondary_codes == ["ASI06-03", "INJ-F02"]
  end

  test "EXAM-INB-03: active KYA + ASI06-01 + FW-I02 — приоритет INJECTION" do
    event = assert_case("EXAM-INB-03")
    assert event.rule_id == "ASI06-01"
    assert event.inbound_policy.secondary_codes == ["FW-I02"]
  end

  test "EXAM-INB-04: quarantine FW-I01 — stage HOMOGRAPH_GUARD" do
    event = assert_case("EXAM-INB-04")
    assert event.event_type == "INBOUND_QUARANTINED"
    assert event.action_taken == "INBOUND_QUARANTINED"
    assert event.inbound_policy.stage == "HOMOGRAPH_GUARD"
    assert event.inbound_policy.secondary_codes == []
  end

  test "EXAM-INB-05: missing KYA + INJ-F02 — ed25519_unauthenticated" do
    event = assert_case("EXAM-INB-05")
    assert event.rule_id == "KYA-INVALID-SIG"
    assert event.key_id == "ed25519_unauthenticated"
    assert event.inbound_policy.secondary_codes == ["INJ-F02"]
  end

  test "EXAM-INB-06: INJ-F06 + FW-I01 + FW-I02 — FW-коды дословно" do
    event = assert_case("EXAM-INB-06")
    assert event.rule_id == "INJ-F06"
    assert event.inbound_policy.secondary_codes == ["FW-I01", "FW-I02"]
  end

  test "обратная совместимость: legacy 10 полей без inbound_policy проходит валидацию" do
    legacy = %{
      schema_version: "siem_event_v1",
      timestamp_utc: "2026-11-28T11:00:00Z",
      severity: "HIGH",
      event_type: "SLICE_REJECTED",
      rule_id: "OLAP-F01",
      agent_id: "olap_adapter_sync",
      key_id: "ed25519_sync_2026q4",
      source_ref: "doc_1:42",
      action_taken: "ROUTING_BLOCKED",
      chain_merkle_root: String.duplicate("0", 64)
    }

    assert SiemExporter.valid_event?(legacy)
    refute Map.has_key?(legacy, :inbound_policy)
  end

  test "честный nil для ALLOW сохраняется" do
    assert {:ok, _text, nil} = InboundPolicy.evaluate("обычный текст")
  end

  test "JSONL сохраняет блок inbound_policy и 10 базовых полей" do
    event = assert_case("EXAM-INB-01")
    jsonl = SiemExporter.to_jsonl([event])
    decoded = jsonl |> String.trim() |> Jason.decode!()

    assert Map.keys(decoded) |> length() == 11
    assert decoded["inbound_policy"]["stage"] == "COMBINED"
    assert decoded["rule_id"] == "KYA-RETIRED"
  end
end
