defmodule FrontierDoc.Telemetry.SiemExporter do
  @moduledoc """
  Экспорт событий живого Merkle WAL в `siem_event_v1` JSONL — пакет «Синхрона» №368.

  Схема `schemas/siem_event_v1.schema.json`: `additionalProperties: false`,
  10 обязательных полей, жёсткие pattern/enum. Модуль не имеет состояния и
  не трогает актор: вызывающий код передаёт снимок цепи, полученный через
  `DocumentActor.audit_chain_snapshot/1`, и список записей WAL.

  Маппинг:
    * `timestamp_utc` — из `entry.timestamp_ms`, UTC ISO-8601 без дробей;
    * `event_type`/`rule_id` — из `entry.event`, `INJ-F*` берётся из `details`;
    * `agent_id` — из `entry.actor` (кортеж `{:ai_agent, role, _}` или atom);
    * `key_id` — из `details.kya.key_id` / `details.key_id`, с детерминированным
      fallback `ed25519_unknown` (схема требует префикс `ed25519_`);
    * `source_ref` — `doc_id` + `seq`, never пустой;
    * `action_taken` — Fail-Closed действие по типу события;
    * `chain_merkle_root` — `last_hash` снимка (корень цепи в текущей модели).

  Несовместимые со схемой записи **не молча отбрасываются**: `export/2`
  возвращает `:invalid` для каждой такой записи в отдельном списке, чтобы
  «Эгида» видела потери, а SIEM не получал урезанных событий.
  """

  @schema_version "siem_event_v1"
  @severities ~w(INFO WARN HIGH CRITICAL)
  @rule_id_regex ~r/^(OLAP-F0[1-6]|INJ-F0[1-6]|T29-R[1-4]|T37-AUTOSTOP|EXAM-F01|FW-[A-Z0-9_-]{2,24}|KYA-[A-Z0-9_-]{2,24}|ASI06-(0[1-9]|10))$/
  @secondary_code_regex ~r/^(OLAP-F0[1-6]|INJ-F0[1-6]|FW-[A-Z0-9_-]{2,24}|KYA-[A-Z0-9_-]{2,24}|ASI06-(0[1-9]|10))$/
  @event_types ~w(SLICE_REJECTED T29_COORDINATION_ALERT T37_KILL_SWITCH EXAM_REJECTED INBOUND_BLOCKED INBOUND_QUARANTINED)
  @actions ~w(ROUTING_BLOCKED INBOUND_QUARANTINED KILL_SWITCH ADMISSION_DENIED)

  @rule_by_event %{
    "SLICE_REJECTED" => "OLAP-F01",
    "T29_COORDINATION_ALERT" => "T29-R1",
    "T37_KILL_SWITCH" => "T37-AUTOSTOP",
    "EXAM_REJECTED" => "EXAM-F01"
  }

  @action_by_event %{
    "SLICE_REJECTED" => "ROUTING_BLOCKED",
    "T29_COORDINATION_ALERT" => "ROUTING_BLOCKED",
    "T37_KILL_SWITCH" => "KILL_SWITCH",
    "EXAM_REJECTED" => "ADMISSION_DENIED"
  }

  @severity_by_event %{
    "SLICE_REJECTED" => "WARN",
    "T29_COORDINATION_ALERT" => "HIGH",
    "T37_KILL_SWITCH" => "CRITICAL",
    "EXAM_REJECTED" => "HIGH"
  }

  @doc "Поля схемы в этом порядке (детерминированный JSONL)."
  @spec fields() :: [atom()]
  def fields do
    [
      :schema_version,
      :timestamp_utc,
      :severity,
      :event_type,
      :rule_id,
      :agent_id,
      :key_id,
      :source_ref,
      :action_taken,
      :chain_merkle_root
    ]
  end

  @doc """
  Преобразует список записей WAL в `{events, invalid}`.

  `events` — готовые map'ы `siem_event_v1`, `invalid` — записи, которые нельзя
  свести к схеме без выдумывания данных.
  """
  @spec export([map()], map()) :: {[map()], [map()]}
  def export(entries, snapshot) when is_list(entries) and is_map(snapshot) do
    root = Map.get(snapshot, :last_hash, Map.get(snapshot, "last_hash"))

    entries
    |> Enum.map(&to_event(&1, root))
    |> Enum.split_with(&match?({:ok, _}, &1))
    |> then(fn {ok, invalid} ->
      {Enum.map(ok, fn {:ok, event} -> event end), Enum.map(invalid, fn {:invalid, e} -> e end)}
    end)
  end

  def export(_, _), do: {[], []}

  @doc "Кодирует события в JSONL (одна строка = одно событие, с завершающим \\n)."
  @spec to_jsonl([map()]) :: binary()
  def to_jsonl(events) when is_list(events) do
    events
    |> Enum.map(fn event ->
      fields() |> Enum.map(&Map.fetch!(event, &1))
    end)
    |> Enum.zip(events)
    |> Enum.map(fn {values, event} ->
      base = Map.new(Enum.zip(fields(), values))

      base =
        case Map.get(event, :inbound_policy) do
          nil -> base
          block -> Map.put(base, :inbound_policy, normalize_inbound_policy(block))
        end

      Jason.encode!(base) <> "\n"
    end)
    |> IO.iodata_to_binary()
  end

  @doc "Валидация события по схеме siem_event_v1 (без внешних зависимостей)."
  @spec valid_event?(map()) :: boolean()
  def valid_event?(event) when is_map(event) do
    keys_ok?(event) and
      Map.get(event, :schema_version) == @schema_version and
      Map.get(event, :severity) in @severities and
      Map.get(event, :event_type) in @event_types and
      Map.get(event, :action_taken) in @actions and
      is_binary(event.timestamp_utc) and Regex.match?(~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/, event.timestamp_utc) and
      is_binary(event.rule_id) and Regex.match?(@rule_id_regex, event.rule_id) and
      is_binary(event.agent_id) and Regex.match?(~r/^[a-z0-9_-]{3,48}$/, event.agent_id) and
      is_binary(event.key_id) and Regex.match?(~r/^ed25519_[a-z0-9_-]{4,48}$/, event.key_id) and
      is_binary(event.source_ref) and byte_size(event.source_ref) in 1..256 and
      is_binary(event.chain_merkle_root) and Regex.match?(~r/^[a-f0-9]{64}$/, event.chain_merkle_root) and
      inbound_policy_valid?(Map.get(event, :inbound_policy))
  end

  def valid_event?(_), do: false

  defp inbound_policy_valid?(nil), do: true

  defp inbound_policy_valid?(block) when is_map(block) do
    Map.keys(block) |> Enum.sort() == [:mode, :secondary_codes, :stage] and
      Map.get(block, :stage) in ~w(KYA HOMOGRAPH_GUARD INJECTION_BARRIER COMBINED) and
      Map.get(block, :mode) in ~w(block quarantine) and
      is_list(Map.get(block, :secondary_codes)) and
      length(Map.get(block, :secondary_codes)) <= 8 and
      Enum.all?(Map.get(block, :secondary_codes), fn code ->
        is_binary(code) and Regex.match?(@secondary_code_regex, code)
      end)
  end

  defp inbound_policy_valid?(_), do: false

  defp keys_ok?(event) do
    keys = Map.keys(event) |> Enum.sort()
    base = Enum.sort(fields())
    keys == base or Enum.sort([:inbound_policy | base]) == keys
  end

  defp normalize_inbound_policy(block) when is_map(block) do
    %{
      stage: Map.get(block, :stage),
      mode: Map.get(block, :mode),
      secondary_codes: Map.get(block, :secondary_codes, [])
    }
  end

  defp normalize_inbound_policy(_), do: %{stage: "COMBINED", mode: "block", secondary_codes: []}

  defp to_event(entry, root) when is_map(entry) do
    event_type = normalize_event(entry)
    details = Map.get(entry, :details, Map.get(entry, "details", %{}))

    event = %{
      schema_version: @schema_version,
      timestamp_utc: timestamp(entry),
      severity: severity(entry, event_type),
      event_type: event_type,
      rule_id: rule_id(entry, event_type),
      agent_id: agent_id(entry),
      key_id: key_id(details),
      source_ref: source_ref(entry),
      action_taken: action(entry, event_type),
      chain_merkle_root: normalize_root(root)
    }

    if valid_event?(event), do: {:ok, event}, else: {:invalid, entry}
  end

  defp to_event(entry, _root), do: {:invalid, entry}

  defp normalize_event(entry) do
    raw = to_string(Map.get(entry, :event, Map.get(entry, "event", "")))
    details = Map.get(entry, :details, Map.get(entry, "details", %{}))

    cond do
      raw in @event_types -> raw
      String.starts_with?(raw, "INJ-F") -> "SLICE_REJECTED"
      String.contains?(raw, "T29") -> "T29_COORDINATION_ALERT"
      String.contains?(raw, "KILL_SWITCH") -> "T37_KILL_SWITCH"
      String.contains?(raw, "EXAM") -> "EXAM_REJECTED"
      is_map(details) and Map.get(details, :t29_alert) == true -> "T29_COORDINATION_ALERT"
      true -> raw
    end
  end

  defp timestamp(entry) do
    ms = Map.get(entry, :timestamp_ms, Map.get(entry, "timestamp_ms"))

    case ms do
      n when is_integer(n) ->
        case DateTime.from_unix(n, :millisecond) do
          {:ok, datetime} -> datetime |> DateTime.truncate(:second) |> DateTime.to_iso8601()
          {:error, _} -> "1970-01-01T00:00:00Z"
        end

      _ ->
        "1970-01-01T00:00:00Z"
    end
  end

  defp severity(entry, event_type) do
    details = Map.get(entry, :details, Map.get(entry, "details", %{}))

    if is_map(details) and Map.get(details, :severity) in @severities do
      Map.get(details, :severity)
    else
      Map.get(@severity_by_event, event_type, "INFO")
    end
  end

  defp rule_id(entry, event_type) do
    details = Map.get(entry, :details, Map.get(entry, "details", %{}))
    raw = if is_map(details), do: Map.get(details, :rule_id, Map.get(details, "rule_id")), else: nil

    if is_binary(raw) and Regex.match?(~r/^(OLAP-F0[1-6]|INJ-F0[1-6]|T29-R[1-4]|T37-AUTOSTOP|EXAM-F01)$/, raw) do
      raw
    else
      Map.get(@rule_by_event, event_type, "OLAP-F01")
    end
  end

  defp agent_id(entry) do
    actor = Map.get(entry, :actor, Map.get(entry, "actor"))

    raw =
      case actor do
        {:ai_agent, role, _limit} -> to_string(role)
        role when is_atom(role) -> to_string(role)
        role when is_binary(role) -> role
        map when is_map(map) -> to_string(Map.get(map, :id, Map.get(map, :agent_id, "unknown")))
        _ -> "unknown"
      end

    sanitized = raw |> String.downcase() |> String.replace(~r/[^a-z0-9_-]/, "_") |> String.slice(0, 48)

    if byte_size(sanitized) >= 3, do: sanitized, else: "unknown_agent"
  end

  defp key_id(details) do
    raw =
      if is_map(details) do
        kya = Map.get(details, :kya, Map.get(details, "kya", %{}))

        if is_map(kya) do
          Map.get(kya, :key_id, Map.get(kya, "key_id", Map.get(details, :key_id, Map.get(details, "key_id"))))
        else
          Map.get(details, :key_id, Map.get(details, "key_id"))
        end
      end

    sanitized =
      case raw do
        value when is_binary(value) and byte_size(value) >= 4 ->
          "ed25519_" <> String.replace(value, ~r/[^a-z0-9_-]/, "_")

        _ ->
          "ed25519_unknown"
      end

    String.slice(sanitized, 0, 56)
  end

  defp source_ref(entry) do
    doc = Map.get(entry, :doc_id, Map.get(entry, "doc_id", "WAL"))
    seq = Map.get(entry, :seq, Map.get(entry, "seq", 0))
    value = "#{doc}:#{seq}"
    if byte_size(value) > 256, do: String.slice(value, 0, 256), else: value
  end

  defp action(entry, event_type) do
    details = Map.get(entry, :details, Map.get(entry, "details", %{}))
    raw = if is_map(details), do: Map.get(details, :action_taken, Map.get(details, "action_taken")), else: nil

    if raw in @actions, do: raw, else: Map.get(@action_by_event, event_type, "ROUTING_BLOCKED")
  end

  defp normalize_root(root) when is_binary(root) and byte_size(root) == 64 do
    String.downcase(root)
  end

  defp normalize_root(_), do: nil
end
