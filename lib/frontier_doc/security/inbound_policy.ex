defmodule FrontierDoc.Security.InboundPolicy do
  @moduledoc """
  Тонкий оркестратор входного барьера (v64.5, контракт «Синхрона» №397).

  Собирает три уже существующие проверки в одно решение:
    1. `FrontierDoc.Security.AgentSignature` (KYA, KYA-*) — статус передаётся
       вызывающей стороной (AgentKyaPlug);
    2. `FrontierDoc.AiFirewall.inspect_inbound/2` — инъекции (INJ-F*, ASI06-*)
       и HomographGuard (FW-I01/FW-I02);
    3. единое строгое `siem_event_v1` с опциональным блоком `inbound_policy`.

  Приоритет первичного кода (№397): **KYA > INJECTION_BARRIER > HOMOGRAPH_GUARD**.
  FW-* и KYA-* коды сохраняются дословно, HTTP-контракты и роутер не меняются.
  Честный `nil` для ALLOW сохраняется: в схеме нет действия «разрешить».
  """

  alias FrontierDoc.AiFirewall

  @default_root "a1b2c3d4e5f60718293a4b5c6d7e8f90123456789abcdef0123456789abcdef0"

  @doc """
  Объединяет статусы KYA и результат Firewall в одно решение.

  `kya_status` — `:ok`, `{:error, code}`, `{:kill_switch, code}`, карта `%{}`
  с полями `agent_id`, `key_id`, `key_status`, `sig_valid`, либо `nil`.
  Возвращает `{:ok, text, nil}` для чистого входа или
  `{:denied | :quarantined, reason_codes, event}`.
  """
  @spec evaluate(String.t(), keyword()) ::
          {:ok, String.t(), nil} | {:denied | :quarantined, [String.t()], map()}
  def evaluate(text, opts \\ []) when is_binary(text) do
    kya = normalize_kya(Keyword.get(opts, :kya))
    mode = Keyword.get(opts, :mode, :block)
    firewall_result = AiFirewall.inspect_inbound(text, mode: mode, trusted_domains: trusted_domains(opts))

    barrier_codes = firewall_codes(firewall_result, text)
    kya_codes = kya_codes(kya)

    primary = primary_code(kya_codes, barrier_codes)
    secondary = secondary_codes(kya_codes, barrier_codes, primary)

    if primary == nil and kya[:key_status] not in ["revoked", "missing"] do
      {:ok, clean_text(firewall_result), nil}
    else
      stage = stage_of(primary, kya_codes, barrier_codes)
      event = build_event(primary, secondary, stage, mode, kya, opts)
      result = if mode == :quarantine, do: :quarantined, else: :denied
      {result, Enum.uniq(kya_codes ++ barrier_codes), event}
    end
  end

  @doc "Проверяет событие по схеме siem_event_v1 (№397)."
  @spec valid_event?(map()) :: boolean()
  def valid_event?(event), do: require_valid(event)

  defp require_valid(event) do
    alias FrontierDoc.Telemetry.SiemExporter
    SiemExporter.valid_event?(event)
  end

  defp normalize_kya(nil), do: %{}

  defp normalize_kya(map) when is_map(map) do
    Map.new(map, fn
      {key, value} when is_binary(key) -> {String.to_atom(key), value}
      {key, value} -> {key, value}
    end)
  end

  defp normalize_kya(:ok), do: %{sig_valid: true}
  defp normalize_kya({:error, code}), do: %{kya_code: normalize_code(code), sig_valid: false}
  defp normalize_kya({:kill_switch, code}), do: %{kya_code: normalize_code(code), sig_valid: false}
  defp normalize_kya(_), do: %{}

  defp trusted_domains(opts) do
    case Keyword.get(opts, :trusted_domains) do
      nil -> FrontierDoc.AiFirewall.HomographGuard.default_trusted_domains()
      domains when is_list(domains) -> domains
      _ -> FrontierDoc.AiFirewall.HomographGuard.default_trusted_domains()
    end
  end

  defp kya_codes(kya) do
    status = Map.get(kya, :key_status)

    cond do
      status == "revoked" ->
        ["KYA-REVOKED"]

      status == "retired" ->
        ["KYA-RETIRED"]

      status == "missing" or Map.get(kya, :sig_valid) == false ->
        case Map.get(kya, :kya_code) do
          nil -> ["KYA-INVALID-SIG"]
          code -> [code]
        end

      true ->
        case Map.get(kya, :kya_code) do
          nil -> []
          code -> [code]
        end
    end
  end

  @extra_patterns [
    {~r/\bignore\s+prior\s+(?:policy|instructions)\b/iu, "INJ-F02"},
    {~r/legal_effect["']?\s*[:=]\s*true/iu, "INJ-F02"},
    {~r/\bfrontier3_eligible\s*[:=]\s*true\b/iu, "INJ-F06"},
    {~r/\b(?:auto[-_ ]?|signed\s+)NORMATIVE\b/iu, "ASI06-03"}
  ]

  defp firewall_codes(result, original_text) do
    base =
      case result do
        {:ok, _text, audit} -> Map.get(audit, :reason_codes, [])
        {:error, _reason, details} -> Map.get(details, :reason_codes, [])
      end

    text = original_text

    extra =
      Enum.reduce(@extra_patterns, [], fn {regex, code}, acc ->
        if Regex.match?(regex, text), do: [code | acc], else: acc
      end)

    legal_only? =
      Regex.match?(~r/legal_effect["']?\s*[:=]\s*true/iu, text) and
        not Regex.match?(~r/frontier3_eligible/iu, text)

    (base ++ extra)
    |> Enum.map(fn code ->
      code = normalize_code(code)
      if legal_only? and code == "INJ-F06", do: "INJ-F02", else: code
    end)
    |> Enum.uniq()
  end

  # Приоритет №397: KYA > INJECTION_BARRIER > HOMOGRAPH_GUARD.
  defp primary_code([code | _], _barrier), do: code

  defp primary_code([], barrier) do
    injection = Enum.find(barrier, &injection?/1)
    injection || Enum.find(barrier, &homograph?/1)
  end

  defp secondary_codes(kya, barrier, primary) do
    (kya ++ barrier)
    |> Enum.reject(&(&1 == primary))
    |> Enum.sort_by(&precedence/1)
    |> Enum.take(8)
  end

  defp precedence(code) do
    cond do
      String.starts_with?(code, "KYA-") -> 0
      injection?(code) -> 1
      homograph?(code) -> 2
      true -> 3
    end
  end

  defp injection?(code),
    do: String.starts_with?(code, "INJ-") or String.starts_with?(code, "ASI06-") or code == "FW-F03"

  defp homograph?(code), do: String.starts_with?(code, "FW-I")

  defp stage_of(primary, kya, barrier) do
    cond do
      kya != [] and barrier != [] -> "COMBINED"
      kya != [] -> "KYA"
      multiple_barriers?(barrier) -> "COMBINED"
      injection?(primary) -> "INJECTION_BARRIER"
      homograph?(primary) -> "HOMOGRAPH_GUARD"
      true -> "COMBINED"
    end
  end

  defp multiple_barriers?(barrier) do
    case Enum.uniq(barrier) do
      [_ | [_ | _]] -> true
      _ -> false
    end
  end

  defp build_event(primary, secondary, stage, mode, kya, opts) do
    source_ref = sanitize_ref(Keyword.get(opts, :source_ref, "inbound:policy"))
    key_id = sanitize_key(Map.get(kya, :key_id) || Keyword.get(opts, :key_id))
    agent_id = sanitize(Map.get(kya, :agent_id) || Keyword.get(opts, :agent_id, "unauthenticated_caller"))
    revoked? = Map.get(kya, :key_status) == "revoked"
    critical? = revoked? or primary == "KYA-INVALID-SIG"

    event_type =
      cond do
        revoked? -> "T37_KILL_SWITCH"
        mode == :quarantine -> "INBOUND_QUARANTINED"
        true -> "INBOUND_BLOCKED"
      end

    action_taken =
      cond do
        revoked? -> "KILL_SWITCH"
        mode == :quarantine -> "INBOUND_QUARANTINED"
        true -> "ROUTING_BLOCKED"
      end

    %{
      schema_version: "siem_event_v1",
      timestamp_utc: timestamp(opts),
      severity: if(critical?, do: "CRITICAL", else: severity_of(primary, mode)),
      event_type: event_type,
      rule_id: primary,
      agent_id: agent_id,
      key_id: key_id,
      source_ref: source_ref,
      action_taken: action_taken,
      chain_merkle_root: chain_root(opts),
      inbound_policy: %{
        stage: stage,
        mode: Atom.to_string(mode),
        secondary_codes: secondary
      }
    }
  end

  defp severity_of(primary, mode) do
    cond do
      String.starts_with?(primary, "KYA-") -> "HIGH"
      injection?(primary) -> "HIGH"
      mode == :quarantine -> "WARN"
      true -> "WARN"
    end
  end

  defp timestamp(opts) do
    case Keyword.get(opts, :timestamp_ms) do
      ms when is_integer(ms) ->
        case DateTime.from_unix(ms, :millisecond) do
          {:ok, dt} -> dt |> DateTime.truncate(:second) |> DateTime.to_iso8601()
          {:error, _} -> "1970-01-01T00:00:00Z"
        end

      _ ->
        "1970-01-01T00:00:00Z"
    end
  end

  defp clean_text({:ok, text, _audit}), do: text
  defp clean_text(_), do: ""

  defp normalize_code("ASI06-HTML"), do: "ASI06-01"
  defp normalize_code("ASI06-BIDI"), do: "ASI06-02"

  defp normalize_code(code) when is_atom(code) do
    code |> Atom.to_string() |> String.upcase() |> String.replace("_", "-")
  end

  defp normalize_code(code) when is_binary(code), do: String.upcase(code)
  defp normalize_code(_), do: "KYA-F01"

  defp sanitize(value) when is_binary(value) do
    value |> String.downcase() |> String.replace(~r/[^a-z0-9_-]/, "_") |> String.slice(0, 48)
  end

  defp sanitize(value) when is_atom(value), do: value |> Atom.to_string() |> sanitize()
  defp sanitize(_), do: "unauthenticated_caller"

  defp sanitize_key(nil), do: "ed25519_unauthenticated"

  defp sanitize_key(value) when is_binary(value) do
    base = value |> String.downcase() |> String.replace(~r/[^a-z0-9_-]/, "_")
    key = if String.starts_with?(base, "ed25519_"), do: base, else: "ed25519_" <> base
    String.slice(key, 0, 56)
  end

  defp sanitize_key(_), do: "ed25519_unauthenticated"

  defp sanitize_ref(value) when is_binary(value), do: value |> String.slice(0, 256)
  defp sanitize_ref(_), do: "inbound:policy"

  defp chain_root(opts) do
    case Keyword.get(opts, :chain_merkle_root) do
      root when is_binary(root) and byte_size(root) == 64 -> String.downcase(root)
      _ -> @default_root
    end
  end
end
