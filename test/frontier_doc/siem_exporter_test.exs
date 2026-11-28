defmodule FrontierDoc.Telemetry.SiemExporterTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.Telemetry.SiemExporter

  @root String.duplicate("a", 64)
  @ts 1_764_000_000_000

  defp entry(event, opts \\ %{}) do
    base = %{
      seq: 1,
      event: event,
      doc_id: "DOC-2026-90100",
      actor: {:ai_agent, :consul_imperator, 500_000},
      details: %{key_id: "consul-key-01"},
      prev_hash: String.duplicate("0", 64),
      entry_hash: @root,
      timestamp_ms: @ts
    }

    Map.merge(base, Map.new(opts))
  end

  test "все 4 типа событий дают валидные siem_event_v1" do
    events = ~w(SLICE_REJECTED T29_COORDINATION_ALERT T37_KILL_SWITCH EXAM_REJECTED)

    {parsed, invalid} =
      SiemExporter.export(Enum.with_index(events) |> Enum.map(fn {e, i} -> entry(e, seq: i + 1) end), %{
        last_hash: @root
      })

    assert invalid == []
    assert length(parsed) == 4
    assert Enum.all?(parsed, &SiemExporter.valid_event?/1)
    assert Enum.map(parsed, & &1.severity) == ["WARN", "HIGH", "CRITICAL", "HIGH"]
    assert Enum.map(parsed, & &1.rule_id) == ["OLAP-F01", "T29-R1", "T37-AUTOSTOP", "EXAM-F01"]

    assert Enum.map(parsed, & &1.action_taken) == [
             "ROUTING_BLOCKED",
             "ROUTING_BLOCKED",
             "KILL_SWITCH",
             "ADMISSION_DENIED"
           ]
  end

  test "INJ-F02 маппится в SLICE_REJECTED с rule_id INJ-F02" do
    {[event], invalid} =
      SiemExporter.export([entry("INJ-F02", details: %{rule_id: "INJ-F02", key_id: "k1"})], %{last_hash: @root})

    assert invalid == []
    assert event.event_type == "SLICE_REJECTED"
    assert event.rule_id == "INJ-F02"
    assert event.severity == "WARN"
  end

  test "agent_id из кортежа {:ai_agent, role, limit}" do
    {[event], _} = SiemExporter.export([entry("SLICE_REJECTED")], %{last_hash: @root})
    assert event.agent_id == "consul_imperator"
    assert event.key_id == "ed25519_consul-key-01"
  end

  test "source_ref включает doc_id и seq; root — из снимка" do
    {[event], _} = SiemExporter.export([entry("SLICE_REJECTED", seq: 42)], %{last_hash: @root})
    assert event.source_ref == "DOC-2026-90100:42"
    assert event.chain_merkle_root == @root
  end

  test "timestamp_utc в формате YYYY-MM-DDTHH:MM:SSZ" do
    {[event], _} = SiemExporter.export([entry("SLICE_REJECTED")], %{last_hash: @root})
    assert Regex.match?(~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/, event.timestamp_utc)
  end

  test "запись со сломанным root не выдумывается, а помечается invalid" do
    {events, invalid} = SiemExporter.export([entry("SLICE_REJECTED")], %{last_hash: "short"})
    assert events == []
    assert length(invalid) == 1
  end

  test "неизвестное событие не становится валидным" do
    {events, invalid} = SiemExporter.export([entry("DOC_CREATED")], %{last_hash: @root})
    assert events == []
    assert length(invalid) == 1
  end

  test "JSONL: одна строка на событие, ровно 10 полей, без лишних" do
    {events, _} = SiemExporter.export([entry("SLICE_REJECTED"), entry("T37_KILL_SWITCH", seq: 2)], %{last_hash: @root})
    jsonl = SiemExporter.to_jsonl(events)
    lines = jsonl |> String.trim_trailing() |> String.split("\n")
    assert length(lines) == 2

    for line <- lines do
      decoded = Jason.decode!(line)
      assert map_size(decoded) == 10
      assert decoded["schema_version"] == "siem_event_v1"
      assert Map.keys(decoded) |> Enum.sort() == SiemExporter.fields() |> Enum.map(&Atom.to_string/1) |> Enum.sort()
    end
  end

  test "пустой WAL даёт пустой JSONL" do
    assert SiemExporter.to_jsonl([]) == ""
  end
end
