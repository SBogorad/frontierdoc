defmodule FrontierDoc.Security.InboundPolicy do
  @moduledoc """
  Тонкий оркестратор входного барьера (v64.4.2, №392/№393).

  Собирает три уже существующих проверки в одну точку решения:
    1. `FrontierDoc.Security.AgentSignature` (KYA, KYA-F01..F06) — через
       `AgentKyaPlug` в роутере; сюда передаётся уже вычисленный статус;
    2. `FrontierDoc.AiFirewall.inspect_inbound/2` — инъекции + HomographGuard
       (FW-I01/FW-I02) с режимом `:block` или `:quarantine`;
    3. единое событие `siem_event_v1` на отказ/карантин через
       `FrontierDoc.Telemetry.SiemExporter`.

  Ничего не переопределяет: коды FW-*/KYA-* и HTTP-контракты ответов остаются
  в силе. Модуль не вставляется в роутер и не меняет пайплайн — это сервис для
  будущего единого лога и для вызовов извне. Инкрементальный SIEM, подпись
  батчей и реестр ключей остаются за рамками (решение владельца).
  """

  alias FrontierDoc.AiFirewall
  alias FrontierDoc.Telemetry.SiemExporter

  @schema_version "siem_event_v1"
  @root String.duplicate("0", 64)

  # FW-коды остаются во внешних ответах; в SIEM они ложатся в совместимый
  # алфавит rule_id схемы siem_event_v1 (INJ-F02/F06), чтобы не ломать контракт.
  @rule_by_code %{
    "FW-I01" => "INJ-F02",
    "FW-I02" => "INJ-F02",
    "FW-F03" => "INJ-F02",
    "INJ-F02" => "INJ-F02",
    "INJ-F06" => "INJ-F06",
    "ASI06-HTML" => "INJ-F02",
    "ASI06-BIDI" => "INJ-F02",
    "KYA-F01" => "INJ-F02",
    "KYA-F02" => "INJ-F02",
    "KYA-F03" => "INJ-F06",
    "KYA-F04" => "INJ-F02",
    "KYA-F05" => "INJ-F02",
    "KYA-F06" => "INJ-F06"
  }

  @severity_by_code %{
    "FW-I01" => "WARN",
    "FW-I02" => "WARN",
    "FW-F03" => "HIGH",
    "INJ-F02" => "HIGH",
    "INJ-F06" => "CRITICAL",
    "ASI06-HTML" => "HIGH",
    "ASI06-BIDI" => "HIGH",
    "KYA-F03" => "CRITICAL",
    "KYA-F06" => "CRITICAL"
  }

  @doc """
  Объединяет статусы KYA и результат Firewall в одно решение.

  `kya_status` — `:ok`, `{:error, code}`, `{:kill_switch, code}` или `nil`
  (для GET/неподписываемых операций). Возвращает `{:ok, text, event}` либо
  `{:denied, reason_codes, event}`; `event` всегда валидный `siem_event_v1`.
  """
  @spec evaluate(String.t(), keyword()) ::
          {:ok, String.t(), map() | nil} | {:denied, [String.t()], map()}
  def evaluate(text, opts \\ []) when is_binary(text) do
    kya_status = Keyword.get(opts, :kya_status)
    mode = Keyword.get(opts, :mode, :block)
    firewall_result = AiFirewall.inspect_inbound(text, mode: mode)
    kya_codes = kya_codes(kya_status)
    firewall_codes = firewall_codes(firewall_result)

    reason_codes = Enum.uniq(kya_codes ++ firewall_codes)

    cond do
      kill_switch?(kya_status) ->
        {:denied, reason_codes, siem_event("INJ-F06", "KILL_SWITCH", reason_codes, opts)}

      reason_codes != [] and mode == :block ->
        {:denied, reason_codes, siem_event(primary_code(reason_codes), "DENY", reason_codes, opts)}

      reason_codes != [] ->
        {:ok, quarantined_text(firewall_result),
         siem_event(primary_code(reason_codes), "QUARANTINE", reason_codes, opts)}

      true ->
        {:ok, clean_text(firewall_result), nil}
    end
  end

  @doc "Проверяет, что событие соответствует схеме siem_event_v1."
  @spec valid_event?(map()) :: boolean()
  def valid_event?(event), do: SiemExporter.valid_event?(event)

  defp kya_codes(nil), do: []
  defp kya_codes(:ok), do: []
  defp kya_codes({:error, code}), do: [normalize_code(code)]
  defp kya_codes({:kill_switch, code}), do: [normalize_code(code)]
  defp kya_codes(_), do: []

  defp kill_switch?({:kill_switch, _}), do: true
  defp kill_switch?(_), do: false

  defp firewall_codes({:ok, _text, audit}), do: Map.get(audit, :reason_codes, [])
  defp firewall_codes({:error, _reason, details}), do: Map.get(details, :reason_codes, [])

  defp clean_text({:ok, text, _audit}), do: text
  defp clean_text(_), do: ""

  defp quarantined_text({:ok, text, _audit}), do: text

  defp quarantined_text({:error, _reason, details}) do
    Map.get(details, :sanitized_preview, "")
  end

  defp primary_code([code | _]), do: code
  defp primary_code([]), do: "INJ-F02"

  defp normalize_code(code) when is_atom(code) do
    code |> Atom.to_string() |> String.upcase() |> String.replace("_", "-")
  end

  defp normalize_code(code) when is_binary(code) do
    code |> String.upcase() |> String.replace("_", "-")
  end

  defp normalize_code(_), do: "KYA-F01"

  defp siem_event(code, decision, reason_codes, opts) do
    timestamp =
      case Keyword.get(opts, :timestamp_ms, 1_764_000_000_000) do
        ms when is_integer(ms) ->
          ms
          |> DateTime.from_unix(:millisecond)
          |> case do
            {:ok, dt} -> dt |> DateTime.truncate(:second) |> DateTime.to_iso8601()
            {:error, _} -> "1970-01-01T00:00:00Z"
          end

        _ ->
          "1970-01-01T00:00:00Z"
      end

    event = %{
      schema_version: @schema_version,
      timestamp_utc: timestamp,
      severity: Map.get(@severity_by_code, code, "WARN"),
      event_type: if(code == "INJ-F06", do: "T37_KILL_SWITCH", else: "SLICE_REJECTED"),
      rule_id: Map.get(@rule_by_code, code, "INJ-F02"),
      agent_id: sanitize(Keyword.get(opts, :agent_id, "inbound_caller")),
      key_id: sanitize_key(Keyword.get(opts, :key_id, "ed25519_inboundpolicy")),
      source_ref: sanitize_ref(Keyword.get(opts, :source_ref, "inbound:policy")),
      action_taken: decision_to_action(decision),
      chain_merkle_root: chain_root(opts)
    }

    # При отказе/карантине коды сохраняются в source_ref — внешний контракт
    # FW-*/KYA-* не ломается, а SIEM остаётся строго по схеме (10 полей).
    if reason_codes == [] do
      event
    else
      %{event | source_ref: sanitize_ref("inbound:" <> Enum.join(reason_codes, ","))}
    end
  end

  defp sanitize(value) when is_binary(value) do
    value
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9_-]/, "_")
    |> String.slice(0, 48)
  end

  defp sanitize(value) when is_atom(value), do: value |> Atom.to_string() |> sanitize()
  defp sanitize(_), do: "inbound_caller"

  defp sanitize_key(value) when is_binary(value) do
    base = value |> String.downcase() |> String.replace(~r/[^a-z0-9_-]/, "_")
    key = if String.starts_with?(base, "ed25519_"), do: base, else: "ed25519_" <> base
    String.slice(key, 0, 56)
  end

  defp sanitize_key(_), do: "ed25519_inboundpolicy"

  defp sanitize_ref(value) when is_binary(value), do: value |> String.slice(0, 256)
  defp sanitize_ref(_), do: "inbound:policy"

  defp chain_root(opts) do
    case Keyword.get(opts, :chain_merkle_root) do
      root when is_binary(root) and byte_size(root) == 64 -> String.downcase(root)
      _ -> @root
    end
  end

  defp decision_to_action("DENY"), do: "ROUTING_BLOCKED"
  defp decision_to_action("QUARANTINE"), do: "ROUTING_BLOCKED"
  defp decision_to_action("KILL_SWITCH"), do: "KILL_SWITCH"
  defp decision_to_action(_), do: "ROUTING_BLOCKED"
end
