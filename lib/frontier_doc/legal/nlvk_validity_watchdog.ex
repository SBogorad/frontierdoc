defmodule FrontierDoc.Legal.NlvkValidityWatchdog do
  @moduledoc """
  Сторож валидности реестра норм NLVK (задача 53.2, Контур B).

  Проверяет пять классов аномалий по каноническим формулам B-03..B-06:
  `zombie_rule`, `orphan_rule`, `temporal_collision`, `supersede_gap`,
  `regulatory_lag_alert`. По умолчанию работает с детерминированным in-memory/ETS
  провайдером из `priv/legal/nlvk_rules_seed.json`. При `FRONTIER_STORAGE=postgres`
  читает `edms_bitemporal_ast_nodes` через `FrontierDoc.PostgresPool`.
  Любая недоступность провайдера или битый seed даёт `:alert` (Fail-Closed), без исключений.
  """

  @counts [:zombie_rule, :orphan_rule, :temporal_collision, :supersede_gap, :regulatory_lag_alert]
  @lag_threshold_seconds 86_400
  @cache :nlvk_validity_seed_cache
  @in_force ["ACTIVE"]
  @next_in_force ["ACTIVE", "PENDING_EFFECT"]

  @doc """
  Возвращает сводку состояния реестра с атомными ключами.

  opts: `:rules` — синтетический набор правил, `:seed_path` — альтернативный файл seed,
  `:now` — фиксированный момент проверки (по умолчанию `DateTime.utc_now/0`).
  """
  def check(opts \\ []) do
    try do
      do_check(opts)
    rescue
      _ -> alert_result(checked_at(opts))
    catch
      _, _ -> alert_result(checked_at(opts))
    end
  end

  @doc "True только если реестр доступен, не пуст и находится в статусе :ok (B-08)."
  def registry_ok? do
    result = check([])
    result.status == :ok and result.rules_count >= 1
  end

  @doc "Активный профиль параметров фронтиров ATK-01..ATK-10 из seed (пакет A)."
  def seed_profile do
    with {:ok, binary} <- File.read(seed_path()),
         {:ok, decoded} <- Jason.decode(binary),
         profile when is_map(profile) <- Map.get(decoded, "profile_a", %{}) do
      Map.new(profile, fn {k, v} -> {to_string(k), v} end)
    else
      _ -> %{}
    end
  end

  @doc "Путь к детерминированному seed реестра NLVK."
  def seed_path do
    app_path = Application.app_dir(:frontier_doc, "priv/legal/nlvk_rules_seed.json")
    fallback = Path.join([File.cwd!(), "priv", "legal", "nlvk_rules_seed.json"])

    if is_binary(app_path) and File.exists?(app_path), do: app_path, else: fallback
  rescue
    _ -> Path.join([File.cwd!(), "priv", "legal", "nlvk_rules_seed.json"])
  end

  # ─── Ядро проверки ────────────────────────────────────────────────────────

  defp do_check(opts) do
    case opt(opts, :rules) do
      nil ->
        case load_rules(opts) do
          {:ok, rules} -> analyze(rules, checked_at(opts))
          {:error, _} -> alert_result(checked_at(opts))
        end

      synthetic when is_list(synthetic) ->
        rules = normalize_rules(synthetic)
        if rules == [], do: alert_result(checked_at(opts)), else: analyze(rules, checked_at(opts))

      _ ->
        alert_result(checked_at(opts))
    end
  end

  defp analyze(rules, checked_at) do
    now = parse_instant(checked_at) || DateTime.utc_now()

    findings =
      Enum.flat_map(rules, &rule_findings(&1, now, rules)) ++ pair_findings(rules)

    counts =
      Map.new(@counts, fn class -> {class, Enum.count(findings, fn {c, _} -> c == class end)} end)

    affected =
      findings
      |> Enum.flat_map(fn {_class, codes} -> codes end)
      |> Enum.reject(&blank?/1)
      |> Enum.uniq()
      |> Enum.sort()

    status =
      if Enum.any?(counts, fn {_class, count} -> count > 0 end), do: :alert, else: :ok

    %{
      status: status,
      counts: counts,
      affected_codes: affected,
      checked_at_utc: checked_at,
      rules_count: length(rules)
    }
  end

  defp rule_findings(rule, now, all_rules) do
    code = rule.regulation_code

    []
    |> add_finding(zombie?(rule, now), :zombie_rule, code)
    |> add_finding(orphan?(rule, all_rules), :orphan_rule, code)
    |> add_finding(lag?(rule), :regulatory_lag_alert, code)
  end

  defp pair_findings(rules) do
    indexed = Enum.with_index(rules)

    Enum.flat_map(indexed, fn {r1, i} ->
      indexed
      |> Enum.drop(i + 1)
      |> Enum.flat_map(fn {r2, _} -> pair_finding(r1, r2) end)
    end)
  end

  defp pair_finding(r1, r2) do
    same_norm = same_norm?(r1, r2)
    linked = same_norm or supersedes?(r1, r2) or supersedes?(r2, r1)

    collision? =
      same_norm and active?(r1) and active?(r2) and
        intervals_overlap?(r1, r2)

    gap? =
      linked and
        (supersede_gap?(r1, r2) or supersede_gap?(r2, r1))

    []
    |> add_finding(collision?, :temporal_collision, [r1.regulation_code, r2.regulation_code])
    |> add_finding(gap?, :supersede_gap, [r1.regulation_code, r2.regulation_code])
  end

  # Одно нарушение = одна запись findings; список кодов служит только для affected_codes.
  defp add_finding(findings, true, class, codes) when is_list(codes) do
    case Enum.reject(codes, &blank?/1) do
      [] -> findings
      clean -> [{class, clean} | findings]
    end
  end

  defp add_finding(findings, true, class, code), do: [{class, [code]} | findings]
  defp add_finding(findings, false, _class, _codes), do: findings

  # ─── Формулы аномалий (B-03..B-06) ────────────────────────────────────────

  # B-03: (source_observed_at - valid_from) > 86400 сек.
  defp lag?(rule) do
    with observed when not is_nil(observed) <- rule.source_observed_at,
         from when not is_nil(from) <- rule.valid_from do
      DateTime.diff(observed, from, :second) > @lag_threshold_seconds
    else
      _ -> true
    end
  end

  # B-04: пустой owner_role или ссылка на несуществующую/неактивную норму.
  defp orphan?(rule, all_rules) do
    blank?(rule.owner_role) or
      (not blank?(rule.parent_ref) and
         not Enum.any?(all_rules, fn candidate ->
           active?(candidate) and matches_ref?(candidate, rule.parent_ref)
         end))
  end

  # ACTIVE с истёкшим valid_to (nil = +бесконечность).
  defp zombie?(rule, now) do
    active?(rule) and not is_nil(rule.valid_to) and DateTime.compare(rule.valid_to, now) == :lt
  end

  # B-05: р1 != р2, одинаковый код, обе ACTIVE, интервалы пересекаются.
  defp intervals_overlap?(r1, r2) do
    le?(r1.valid_from, r2.valid_to) and le?(r2.valid_from, r1.valid_to)
  end

  defp le?(:infinity, :infinity), do: true
  defp le?(:infinity, _), do: false
  defp le?(_, :infinity), do: true
  defp le?(nil, _), do: false
  defp le?(_, nil), do: true
  defp le?(%DateTime{} = a, %DateTime{} = b), do: DateTime.compare(a, b) in [:lt, :eq]

  # B-06: соседние ревизии k -> k+1 с разрывом > 1 сек либо prev остался ACTIVE.
  defp supersede_gap?(prev, next) do
    linked_by_revision =
      case {prev.revision, next.revision} do
        {p, n} when is_integer(p) and is_integer(n) -> n == p + 1
        _ -> false
      end

    linked_by_id = not blank?(next.supersedes_id) and matches_ref?(prev, next.supersedes_id)

    statuses_ok =
      prev.status in ["SUPERSEDED", "ACTIVE"] and next.status in @next_in_force

    (linked_by_revision or linked_by_id) and statuses_ok and
      (time_gap?(prev, next) or active?(prev))
  end

  defp time_gap?(prev, next) do
    cond do
      is_nil(prev.valid_to) -> false
      is_nil(next.valid_from) -> true
      true -> DateTime.diff(next.valid_from, prev.valid_to, :second) > 1
    end
  end

  defp same_norm?(r1, r2) do
    r1.regulation_code == r2.regulation_code or
      (not blank?(r1.doc_logical_id) and r1.doc_logical_id == r2.doc_logical_id)
  end

  defp supersedes?(rule, other) do
    not blank?(rule.supersedes_id) and matches_ref?(other, rule.supersedes_id)
  end

  defp matches_ref?(rule, ref) do
    [rule.rule_id, rule.regulation_code, rule.doc_logical_id]
    |> Enum.reject(&blank?/1)
    |> Enum.any?(fn candidate -> to_string(candidate) == to_string(ref) end)
  end

  defp active?(rule), do: rule.status in @in_force

  # ─── Загрузка и нормализация ───────────────────────────────────────────────

  defp load_rules(opts) do
    case System.get_env("FRONTIER_STORAGE") do
      "postgres" ->
        load_postgres()

      _ ->
        seed_from_opts =
          case opt(opts, :seed_path) do
            nil -> seed_path()
            p when is_binary(p) -> p
            _ -> ""
          end

        load_seed(seed_from_opts)
    end
  end

  defp load_seed(path) do
    ensure_cache()

    mtime =
      case File.stat(path) do
        {:ok, stat} -> stat.mtime
        _ -> nil
      end

    case :ets.lookup(@cache, path) do
      [{^path, ^mtime, rules}] -> {:ok, rules}
      _ -> decode_seed(path, mtime)
    end
  end

  defp decode_seed(path, mtime) do
    with {:ok, binary} <- File.read(path),
         {:ok, decoded} <- Jason.decode(binary),
         raw when is_list(raw) and raw != [] <- Map.get(decoded, "rules", decoded),
         rules = normalize_rules(raw),
         true <- rules != [] do
      :ets.insert(@cache, {path, mtime, rules})
      {:ok, rules}
    else
      _ -> {:error, :bad_seed}
    end
  end

  defp ensure_cache do
    :ets.new(@cache, [:named_table, :public, read_concurrency: true])
  rescue
    ArgumentError -> :ok
  end

  defp postgres_cache_ttl_ms do
    case System.get_env("FRONTIER_NLVK_CACHE_TTL_MS") do
      raw when is_binary(raw) ->
        case Integer.parse(raw) do
          {n, ""} when n >= 0 -> n
          _ -> 5_000
        end

      _ ->
        5_000
    end
  end

  defp load_postgres do
    ttl = postgres_cache_ttl_ms()
    now_ms = System.monotonic_time(:millisecond)

    if ttl > 0 do
      ensure_cache()

      case :ets.lookup(@cache, :postgres_rules_cache) do
        [{:postgres_rules_cache, cached_at_ms, rules}] when now_ms - cached_at_ms < ttl ->
          {:ok, rules}

        _ ->
          fetch_postgres_and_cache(now_ms)
      end
    else
      fetch_postgres_uncached()
    end
  end

  defp fetch_postgres_and_cache(now_ms) do
    case fetch_postgres_uncached() do
      {:ok, rules} ->
        :ets.insert(@cache, {:postgres_rules_cache, now_ms, rules})
        {:ok, rules}

      err ->
        err
    end
  end

  defp fetch_postgres_uncached do
    with {:module, _} <- Code.ensure_loaded(Postgrex),
         pool when not is_nil(pool) <- Process.whereis(FrontierDoc.PostgresPool),
         {:ok, %{rows: rows}} <-
           Postgrex.query(
             pool,
             """
             SELECT doc_id, revision, ast_payload, lower(valid_period), upper(valid_period),
                    source_observed_at, owner_role, status
             FROM edms_bitemporal_ast_nodes
             WHERE status <> 'VOIDED'
             """,
             []
           ) do
      rules = rows |> Enum.map(&postgres_row_to_rule/1) |> normalize_rules()
      if rules == [], do: {:error, :postgres_empty}, else: {:ok, rules}
    else
      _ -> {:error, :postgres_unavailable}
    end
  end

  defp postgres_row_to_rule([doc_id, revision, payload, valid_from, valid_to, observed, owner, status]) do
    decoded =
      case Jason.decode(payload || "{}") do
        {:ok, map} when is_map(map) -> map
        _ -> %{}
      end

    decoded
    |> Map.put("regulation_code", Map.get(decoded, "regulation_code", doc_id))
    |> Map.put("rule_id", "NLVK-" <> to_string(doc_id) <> "-R" <> to_string(revision))
    |> Map.put("revision", revision)
    |> Map.put("valid_from", valid_from)
    |> Map.put("valid_to", valid_to)
    |> Map.put("source_observed_at", observed)
    |> Map.put("owner_role", owner)
    |> Map.put("status", status)
  end

  defp postgres_row_to_rule(_), do: %{}

  defp normalize_rules(rules) do
    rules
    |> Enum.map(&normalize_rule/1)
    |> Enum.reject(&(&1 == :invalid))
  end

  defp normalize_rule(rule) when is_map(rule) do
    code = first(rule, [:regulation_code, :doc_logical_id, :doc_id, "regulation_code", "doc_logical_id"])

    if blank?(code) do
      :invalid
    else
      %{
        regulation_code: to_string(code),
        rule_id: first(rule, [:rule_id, :id, "rule_id", "id"]),
        doc_logical_id: first(rule, [:doc_logical_id, "doc_logical_id"]),
        status: status_of(first(rule, [:status, "status"])),
        owner_role: first(rule, [:owner_role, "owner_role"]),
        parent_ref: first(rule, [:parent_ref, "parent_ref"]),
        valid_from: parse_instant(first(rule, [:valid_from, "valid_from"])),
        valid_to: parse_instant(first(rule, [:valid_to, "valid_to"])),
        source_observed_at: parse_instant(first(rule, [:source_observed_at, "source_observed_at"])),
        revision: parse_int(first(rule, [:revision, "revision"])),
        supersedes_id: first(rule, [:supersedes_id, "supersedes_id"])
      }
    end
  end

  defp normalize_rule(_), do: :invalid

  defp first(map, keys) when is_map(map) do
    Enum.find_value(keys, fn key ->
      value = Map.get(map, key)
      if blank?(value), do: nil, else: value
    end)
  end

  defp status_of(nil), do: ""
  defp status_of(value), do: value |> to_string() |> String.trim() |> String.upcase()

  defp parse_int(value) when is_integer(value), do: value
  defp parse_int(value) when is_binary(value), do: String.to_integer(String.trim(value))
  defp parse_int(_), do: nil

  defp parse_instant(nil), do: nil

  defp parse_instant(%DateTime{} = dt), do: dt

  defp parse_instant(%Date{} = date) do
    with {:ok, naive} <- NaiveDateTime.new(date, ~T[00:00:00]),
         {:ok, dt} <- DateTime.from_naive(naive, "Etc/UTC") do
      dt
    else
      _ -> nil
    end
  end

  defp parse_instant(value) when is_integer(value) do
    case DateTime.from_unix(value, :second) do
      {:ok, dt} -> dt
      _ -> nil
    end
  end

  defp parse_instant(value) when is_binary(value) do
    case String.trim(value) do
      "" ->
        nil

      text ->
        case DateTime.from_iso8601(text) do
          {:ok, dt, _} ->
            dt

          _ ->
            case NaiveDateTime.from_iso8601(text) do
              {:ok, naive} ->
                case DateTime.from_naive(naive, "Etc/UTC") do
                  {:ok, dt} -> dt
                  _ -> nil
                end

              _ ->
                case Date.from_iso8601(text) do
                  {:ok, date} -> parse_instant(date)
                  _ -> nil
                end
            end
        end
    end
  end

  defp parse_instant(_), do: nil

  # ─── Утилиты ──────────────────────────────────────────────────────────────

  defp blank?(value) when is_nil(value), do: true
  defp blank?(value) when is_binary(value), do: String.trim(value) == ""
  defp blank?(_), do: false

  defp opt(opts, key) when is_map(opts), do: Map.get(opts, key)
  defp opt(opts, key) when is_list(opts), do: Keyword.get(opts, key)
  defp opt(_, _), do: nil

  defp checked_at(opts) do
    case parse_instant(opt(opts, :now)) do
      %DateTime{} = dt -> DateTime.to_iso8601(dt |> DateTime.shift_zone!("Etc/UTC") |> DateTime.truncate(:second))
      _ -> DateTime.utc_now() |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    end
  end

  defp alert_result(checked_at) do
    %{
      status: :alert,
      counts: Map.new(@counts, fn class -> {class, 0} end),
      affected_codes: [],
      checked_at_utc: checked_at,
      rules_count: 0
    }
  end
end
