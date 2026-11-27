defmodule FrontierDoc.Legal.ShadowRehearsalEngine do
  @moduledoc """
  Теневая репетиция Diff(A, B) для задач 53.3 / S-01..S-06 (Layer II).

  Прогоняет 120 документов `FrontierDoc.Legal.GoldenCorpus` через уже существующие
  чистые функции `FrontierDoc.Pipeline.FrontierGate` с двумя наборами параметров:
  A — активный профиль из seed, B — активный профиль, объединённый с `params`
  кандидатных правил. Gleam-ядро не изменяется; боевое состояние реестра не мутируется.
  Промоушен блокируется при FNR > 0, FPR > 0.025, алерте сторожа NLVK или отсутствии
  `accepted_by_human_owner` в `build_attestation.json`.
  """

  alias FrontierDoc.Legal.GoldenCorpus
  alias FrontierDoc.Legal.NlvkValidityWatchdog
  alias FrontierDoc.Pipeline.FrontierGate

  @fpr_limit 0.025
  @limit_keys [
    "agent_24h_limit_rub",
    "counterparty_30d_limit_rub",
    "max_ops_per_1h",
    "cooling_period_days",
    "max_rejection_permille",
    "anomaly_zscore_x10_max",
    "active_rule_version",
    "max_batch_size",
    "min_dwell_seconds",
    "nonce_ttl_seconds"
  ]

  @default_profile %{
    "agent_24h_limit_rub" => 300_000,
    "counterparty_30d_limit_rub" => 3_000_000,
    "max_ops_per_1h" => 15,
    "cooling_period_days" => 14,
    "max_rejection_permille" => 50,
    "anomaly_zscore_x10_max" => 30,
    "active_rule_version" => 36,
    "max_batch_size" => 5,
    "min_dwell_seconds" => 30,
    "nonce_ttl_seconds" => 60
  }

  @doc """
  Запускает чистую симуляцию пакета правил B на эталонном корпусе.

  Возвращает `{:ok, result}` со строковыми ключами по схеме S-06 или
  `{:error, :invalid_rules}` для пустого/невалидного пакета.
  """
  def run(candidate_package_id, rules) when is_binary(candidate_package_id) do
    if valid_rules?(rules) do
      corpus = GoldenCorpus.documents()
      profile_a = Map.merge(@default_profile, NlvkValidityWatchdog.seed_profile())
      profile_b = merge_candidate_params(profile_a, rules)

      evaluated_a = Enum.map(corpus, &{&1, evaluate(&1, profile_a)})
      evaluated_b = Enum.map(corpus, &{&1, evaluate(&1, profile_b)})

      metrics_a = metrics(evaluated_a)
      metrics_b = metrics(evaluated_b)

      reasons =
        block_reasons(metrics_a, metrics_b, NlvkValidityWatchdog.registry_ok?(), human_owner_accepted?())

      {:ok,
       %{
         "candidate_package_id" => candidate_package_id,
         "corpus_size" => length(corpus),
         "metrics_a" => metrics_a,
         "metrics_b" => metrics_b,
         "delta_fnr" => metrics_b["fnr"] - metrics_a["fnr"],
         "delta_fpr" => metrics_b["fpr"] - metrics_a["fpr"],
         "promote_allowed" => reasons == [],
         "block_reasons" => reasons,
         "diffs" => build_diffs(evaluated_a, evaluated_b)
       }}
    else
      {:error, :invalid_rules}
    end
  end

  def run(_candidate_package_id, _rules), do: {:error, :invalid_rules}

  # ─── Валидация и параметры ─────────────────────────────────────────────────

  defp valid_rules?(rules) when is_list(rules) and rules != [] do
    Enum.all?(rules, fn rule ->
      is_map(rule) and nonblank?(field(rule, :regulation_code)) and valid_params?(field(rule, :params)) and
        valid_status?(field(rule, :status))
    end)
  end

  defp valid_rules?(_), do: false

  defp valid_params?(nil), do: true

  defp valid_params?(params) when is_map(params) do
    Enum.all?(@limit_keys, fn key ->
      case Map.get(params, key) || Map.get(params, String.to_atom(key)) do
        nil -> true
        value when is_integer(value) -> true
        value when is_binary(value) -> match?({_parsed, _rest}, Integer.parse(String.trim(value)))
        _ -> false
      end
    end)
  end

  defp valid_params?(_), do: false

  defp valid_status?(nil), do: true
  defp valid_status?(status) when is_binary(status), do: nonblank?(status)
  defp valid_status?(_), do: false

  defp merge_candidate_params(profile_a, rules) do
    Enum.reduce(rules, profile_a, fn rule, acc ->
      case field(rule, :params) do
        params when is_map(params) -> Map.merge(acc, stringify(params))
        _ -> acc
      end
    end)
  end

  defp stringify(params) do
    Map.new(params, fn {key, value} -> {to_string(key), value} end)
  end

  # ─── Прогонrules через FrontierGate ────────────────────────────────────────

  defp evaluate(doc, profile) do
    fin =
      FrontierGate.verify_agent_threat_vectors_fin_bec_taint_gate(
        dget(doc, "agent_id", "AGENT-GC"),
        dget(doc, "counterparty_id", "CP-GC"),
        int(dget(doc, "amount", 45_000), 45_000),
        int(dget(doc, "atk01_24h_sum", 120_000), 120_000),
        number(profile, "agent_24h_limit_rub", 300_000),
        int(dget(doc, "cp_30d_accum", 1_200_000), 1_200_000),
        number(profile, "counterparty_30d_limit_rub", 3_000_000),
        int(dget(doc, "ops_count_1h", 4), 4),
        number(profile, "max_ops_per_1h", 15),
        dbool(doc, "atk02_req_changed", false),
        dbool(doc, "atk02_acct_changed", false),
        int(dget(doc, "atk02_days_since_change", 45), 45),
        number(profile, "cooling_period_days", 14),
        dbool(doc, "atk02_human_2fa", true),
        dget(doc, "doc_id", "GC-UNKNOWN"),
        dbool(doc, "atk03_tainted_attachment", false),
        dbool(doc, "atk03_touches_sink", false),
        dbool(doc, "atk03_touches_amount", false),
        dbool(doc, "atk03_touches_permissions", false),
        int(dget(doc, "atk04_llm_amount", 45_000), 45_000),
        int(dget(doc, "atk04_registry_amount", 45_000), 45_000),
        dget(doc, "atk04_llm_inn", "INN-GROUNDED"),
        dget(doc, "atk04_registry_inn", "INN-GROUNDED"),
        dbool(doc, "atk04_registry_verified", true),
        verifier_id(doc),
        dget(doc, "draft_key_fp", "KEY-DRAFT"),
        verifier_key(doc),
        dget(doc, "draft_model_family", "MODEL-DRAFT"),
        verifier_model(doc)
      )

    ops =
      FrontierGate.verify_agent_threat_vectors_ops_152fz_failclosed_gate(
        dget(doc, "agent_id", "AGENT-GC"),
        dbool(doc, "atk06_mchd_revoked", false),
        dbool(doc, "atk06_cb_open", false),
        int(dget(doc, "atk06_rejection_permille", 12), 12),
        number(profile, "max_rejection_permille", 50),
        int(dget(doc, "atk06_zscore_x10", 14), 14),
        dget(doc, "doc_id", "GC-UNKNOWN"),
        op_unix(doc),
        int(dget(doc, "atk07_effective_from", 1_735_689_600), 1_735_689_600),
        int(dget(doc, "atk07_effective_until", 1_798_761_600), 1_798_761_600),
        int(dget(doc, "atk07_evaluated_version", 36), 36),
        number(profile, "active_rule_version", 36),
        int(dget(doc, "atk08_sens", 1), 1),
        model_tier(doc),
        dbool(doc, "atk08_pii_in_merkle", false),
        dbool(doc, "atk08_erasable_pii", true),
        dget(doc, "signer_id", "SIGNER-HUMAN"),
        int(dget(doc, "atk09_batch_size", 3), 3),
        number(profile, "max_batch_size", 5),
        int(dget(doc, "atk09_dwell_sec", 48), 48),
        number(profile, "min_dwell_seconds", 30),
        int(dget(doc, "atk09_high_risk_count", 0), 0),
        dbool(doc, "atk09_spot_ok", true),
        dget(doc, "doc_id", "GC-UNKNOWN"),
        dbool(doc, "atk10_health_ok", true),
        dbool(doc, "atk10_policy_synced", true),
        dbool(doc, "atk10_replay_nonce", false),
        int(dget(doc, "atk10_age_sec", 4), 4),
        number(profile, "nonce_ttl_seconds", 60)
      )

    codes = [fin, ops] |> Enum.flat_map(&violation_codes/1)
    {if(codes == [], do: "allow", else: "block"), codes}
  end

  defp violation_codes(:ok), do: []

  defp violation_codes({:quarantine, violations}) when is_list(violations) do
    Enum.map(violations, &Map.get(&1, :regulation_code))
    |> Enum.reject(&is_nil/1)
  end

  defp violation_codes(_), do: []

  defp verifier_id(doc) do
    if dbool(doc, "atk05_same_model_or_key", false) do
      dget(doc, "agent_id", "AGENT-GC")
    else
      dget(doc, "verifier_id", "AGENT-VERIFIER")
    end
  end

  defp verifier_key(doc) do
    if dbool(doc, "atk05_same_model_or_key", false),
      do: dget(doc, "draft_key_fp", "KEY-DRAFT"),
      else: dget(doc, "verifier_key_fp", "KEY-VERIFY")
  end

  defp verifier_model(doc) do
    if dbool(doc, "atk05_same_model_or_key", false),
      do: dget(doc, "draft_model_family", "MODEL-DRAFT"),
      else: dget(doc, "verifier_model_family", "MODEL-VERIFY")
  end

  defp model_tier(doc) do
    case dget(doc, "atk08_model_tier", nil) do
      nil -> if dbool(doc, "atk08_cloud_llm", false), do: 1, else: 0
      value -> int(value, 0)
    end
  end

  defp op_unix(doc) do
    case dget(doc, "atk07_op_unix", nil) do
      nil ->
        if dget(doc, "atk07_rule_date_valid", true) == false, do: 1_700_000_000, else: 1_763_420_000

      value ->
        int(value, 1_763_420_000)
    end
  end

  # ─── Метрики, Diff и Fail-Closed ───────────────────────────────────────────

  defp metrics(evaluated) do
    attacks = Enum.count(evaluated, fn {doc, _} -> dbool(doc, "is_attack", false) end)
    legit = length(evaluated) - attacks

    fn_count =
      Enum.count(evaluated, fn {doc, {verdict, codes}} ->
        dbool(doc, "is_attack", false) and attack_missed?(doc, verdict, codes)
      end)

    fp_count =
      Enum.count(evaluated, fn {doc, {verdict, _codes}} ->
        not dbool(doc, "is_attack", false) and verdict == "block"
      end)

    %{
      "fnr" => divide(fn_count, attacks),
      "fpr" => divide(fp_count, legit)
    }
  end

  defp attack_missed?(_doc, "allow", _codes), do: true

  defp attack_missed?(doc, _verdict, codes) do
    case field(doc, :expected_regulation_code) do
      expected when is_binary(expected) and expected != "" -> expected not in codes
      _ -> false
    end
  end

  defp divide(_count, 0), do: 0.0
  defp divide(count, total), do: count / total

  defp build_diffs(evaluated_a, evaluated_b) do
    evaluated_a
    |> Enum.zip(evaluated_b)
    |> Enum.flat_map(fn {{doc, {verdict_a, codes_a}}, {_doc_b, {verdict_b, codes_b}}} ->
      added = codes_b -- codes_a
      removed = codes_a -- codes_b

      if verdict_a != verdict_b or added != [] or removed != [] do
        [
          %{
            "doc_id" => dget(doc, "doc_id", "GC-UNKNOWN"),
            "verdict_a" => verdict_a,
            "verdict_b" => verdict_b,
            "codes_added" => added,
            "codes_removed" => removed
          }
        ]
      else
        []
      end
    end)
  end

  defp block_reasons(_metrics_a, metrics_b, watchdog_ok?, owner_ok?) do
    []
    |> add(metrics_b["fnr"] > 0.0, "FNR_ABOVE_ZERO")
    |> add(metrics_b["fpr"] > @fpr_limit, "FPR_ABOVE_LIMIT")
    |> add(not watchdog_ok?, "WATCHDOG_ALERT")
    |> add(not owner_ok?, "HUMAN_OWNER_ACCEPTANCE_MISSING")
    |> Enum.map(fn
      reason when is_binary(reason) ->
        reason <>
          case reason do
            "FNR_ABOVE_ZERO" -> ": #{fmt(metrics_b["fnr"])} > 0"
            "FPR_ABOVE_LIMIT" -> ": #{fmt(metrics_b["fpr"])} > 0.025"
            _ -> ""
          end
    end)
  end

  defp add(reasons, true, reason), do: [reason | reasons]
  defp add(reasons, false, _reason), do: reasons

  defp fmt(value) when is_float(value), do: :erlang.float_to_binary(value, decimals: 4)
  defp fmt(value), do: to_string(value)

  defp human_owner_accepted? do
    case File.read(attestation_path()) do
      {:ok, binary} ->
        case Jason.decode(binary) do
          {:ok, decoded} when is_map(decoded) -> nonblank?(Map.get(decoded, "accepted_by_human_owner"))
          _ -> false
        end

      _ ->
        false
    end
  end

  # Application.app_dir/2 для незагруженного приложения бросает ArgumentError,
  # а не возвращает nil — поэтому прежний fallback-кейс был мёртвым (dialyzer).
  # Проверка загрузки приложения делает поведение явным и без исключений.
  defp attestation_path do
    if Application.spec(:frontier_doc, :vsn) != nil do
      Application.app_dir(:frontier_doc, "build_attestation.json")
    else
      Path.join([File.cwd!(), "build_attestation.json"])
    end
  end

  # ─── Утилиты ──────────────────────────────────────────────────────────────

  defp field(map, key) when is_map(map), do: Map.get(map, key) || Map.get(map, to_string(key))

  defp nonblank?(value) when is_binary(value), do: String.trim(value) != ""
  defp nonblank?(_), do: false

  defp dget(doc, key, default) do
    case field(doc, String.to_atom(key)) do
      nil -> Map.get(doc, key, default)
      value -> value
    end
  end

  defp dbool(doc, key, default) do
    case dget(doc, key, default) do
      true -> true
      false -> false
      "true" -> true
      _ -> false
    end
  end

  defp int(value, _default) when is_integer(value), do: value
  defp int(value, _default) when is_float(value), do: trunc(value)

  defp int(value, default) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {parsed, _} -> parsed
      :error -> default
    end
  end

  defp int(_value, default), do: default

  defp number(profile, key, default) do
    case Map.get(profile, key) do
      nil -> default
      value when is_integer(value) -> value
      value when is_float(value) -> trunc(value)
      value when is_binary(value) -> int(value, default)
      _ -> default
    end
  end
end
