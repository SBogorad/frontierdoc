defmodule FrontierDoc.Registry.DocumentRegistry do
  @moduledoc """
  S-01 DocumentRegistry, первый срез v66.3.0 (ТЗ №673 / DEC-002).

  Два бэкенда:
    * `:ets` — детерминированный fallback для тестов;
    * `:postgres` — Tier 3 (транзакционный SUPERSEDED) через `:postgrex`.

  При `FRONTIER_STORAGE=postgres` и отказе БД — **строго fail-closed**
  `{:error, :storage_unavailable, 503, "KeyRegistryUnavailable"}`-аналог
  `RegistryUnavailable`: никакого тихого перехода на ETS в проде.

  Канон `context_sha256` 1-в-1 с контрактом «Архимеда» №675:
    s01_parent_ctx_v1|parent_doc_id|parent_status|parent_amount|parent_legal_hold|
    active_mchd_003_fp|cumulative_children_amount|doc_id:amount:valid_from:valid_to,...
  Дети — строго `broadcasted`, отсортированы по `doc_id`.

  АНТИ-РЕГРЕССИЯ (№677 / №672): `actor_trust_level`, `role`, `mchd_003_fp`
  принимаются ТОЛЬКО из серверного реестра (imported `ActorRecord`), никогда
  из тела или заголовков клиента. 100% @spec, src/ не трогается.
  """

  alias FrontierDoc.Security.VerdictV1
  alias FrontierDoc.Storage.Adapter.PostgresAdapter

  @ets_table :frontier_doc_s01_registry
  @storage_env "FRONTIER_STORAGE"

  @type actor :: %{
          actor_id: String.t(),
          actor_trust_level: String.t(),
          role: String.t(),
          mchd_003_fp: String.t() | nil
        }

  @type result :: {:ok, map()} | {:error, atom(), non_neg_integer(), String.t()}

  @doc "Каноническая строка контекста (для золотых векторов и тестов)."
  @spec canonical_context_string(map()) :: String.t()
  def canonical_context_string(ctx) when is_map(ctx) do
    parent = Map.get(ctx, :parent_doc_id) || Map.get(ctx, "parent_doc_id", "")
    status = Map.get(ctx, :parent_status) || Map.get(ctx, "parent_status", "")
    amount = Map.get(ctx, :parent_amount) || Map.get(ctx, "parent_amount", 0)
    hold = Map.get(ctx, :parent_legal_hold) || Map.get(ctx, "parent_legal_hold", false)
    mchd = Map.get(ctx, :active_mchd_003_fp) || Map.get(ctx, "active_mchd_003_fp", "")

    children =
      Map.get(ctx, :children) || Map.get(ctx, "children") ||
        Map.get(ctx, :broadcasted_children) || Map.get(ctx, "broadcasted_children", [])

    cumulative =
      case Map.get(ctx, :cumulative_children_amount) || Map.get(ctx, "cumulative_children_amount") do
        nil ->
          Map.get(ctx, :children, [])
          |> Enum.filter(fn c -> fetch_str(c, :status, "broadcasted") == "broadcasted" end)
          |> Enum.sum_by(&fetch_num(&1, :amount))

        n when is_integer(n) ->
          n

        n ->
          fetch_num(%{value: n}, :value)
      end

    children_part =
      children
      |> Enum.filter(fn c ->
        status = fetch_str(c, :status, "broadcasted")
        status == "broadcasted"
      end)
      |> Enum.sort_by(&fetch_str(&1, :doc_id))
      |> Enum.map_join(",", fn c ->
        [fetch_str(c, :doc_id), fetch_num(c, :amount), fetch_num(c, :valid_from), fetch_num(c, :valid_to)]
        |> Enum.join(":")
      end)

    [
      "s01_parent_ctx_v1",
      parent,
      status,
      to_string(amount),
      boolean_word(hold),
      mchd,
      to_string(cumulative),
      children_part
    ]
    |> Enum.join("|")
  end

  @doc "SHA-256 канонического контекста (нижний hex)."
  @spec context_sha256(map()) :: String.t()
  def context_sha256(ctx) do
    canonical = canonical_context_string(ctx)
    :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)
  end

  @doc "Инициализация ETS-таблицы (идемпотентно)."
  @spec ensure_table() :: :ok
  def ensure_table do
    if :ets.whereis(@ets_table) == :undefined do
      :ets.new(@ets_table, [:set, :public, :named_table])
    end

    :ok
  end

  @doc "Положить документ в хранилище (ETS в тестах, Tier 3 PostgreSQL в проде)."
  @spec put_document(map()) :: {:ok, map()} | {:error, atom(), 503, String.t()}
  def put_document(doc) when is_map(doc) do
    id = fetch_str(doc, :doc_id)

    case backend() do
      :postgres ->
        record = %{
          valid_from: Map.get(doc, :valid_from, Map.get(doc, "valid_from", System.system_time(:second))),
          valid_to: Map.get(doc, :valid_to, Map.get(doc, "valid_to", System.system_time(:second) + 365 * 86_400)),
          owner_role: Map.get(doc, :owner_role, "registrar"),
          payload: doc
        }

        case PostgresAdapter.put(id, record) do
          :ok -> {:ok, doc}
          {:error, _} -> storage_error(:postgres_unavailable)
        end

      :ets ->
        ensure_table()
        :ets.insert(@ets_table, {{:doc, id}, doc})
        {:ok, doc}
    end
  end

  @doc "Положить доверенную запись актора в реестр (только ETS-бэкенд)."
  @spec put_actor(actor()) :: {:ok, actor()}
  def put_actor(actor) when is_map(actor) do
    ensure_table()
    :ets.insert(@ets_table, {{:actor, actor.actor_id}, actor})
    {:ok, actor}
  end

  @doc "Доверенная запись актора — единственный источник trust/mchd."
  @spec get_actor(String.t()) :: {:ok, actor()} | {:error, atom(), 503, String.t()}
  def get_actor(actor_id) when is_binary(actor_id) and byte_size(actor_id) > 0 do
    ensure_table()

    case :ets.lookup(@ets_table, {:actor, actor_id}) do
      [{_, actor}] -> {:ok, actor}
      _ -> storage_error(:actor_not_found)
    end
  end

  def get_actor(_), do: storage_error(:invalid_actor)

  @doc """
  Снимок контекста родителя: 503 при отказе storage в режиме postgres,
  при отсутствии документа — тоже 503 (fail-closed, не пустой контекст).
  """
  @spec get_context(String.t()) :: result()
  def get_context(doc_id) when is_binary(doc_id) and byte_size(doc_id) > 0 do
    case backend() do
      :ets ->
        ensure_table()

        case :ets.lookup(@ets_table, {:doc, doc_id}) do
          [{_, doc}] -> {:ok, build_context(doc)}
          _ -> storage_error(:document_not_found)
        end

      :postgres ->
        case PostgresAdapter.get(doc_id) do
          {:ok, %{payload: payload}} when is_map(payload) ->
            {:ok, build_context(payload)}

          {:error, :not_found} ->
            storage_error(:document_not_found)

          {:error, _} ->
            storage_error(:postgres_unavailable)
        end
    end
  end

  def get_context(_), do: storage_error(:invalid_doc_id)

  @doc """
  Переход статуса. `command` НЕ содержит доверенных полей — trust/mchd/role
  берутся из реестра по `command.actor_id`. Возвращает verdict + reason_code.
  """
  @spec transition(map(), map()) :: result()
  @statuses ~w(draft broadcasted cancelled superseded legal_hold)

  def transition(doc, command) when is_map(doc) and is_map(command) do
    with {:ok, actor} <- get_actor(fetch_str(command, :actor_id)) do
      from = fetch_str(doc, :status)
      to = fetch_str(command, :to_status)
      trusted_trust = actor.actor_trust_level
      trusted_mchd = actor.mchd_003_fp
      expected = fetch_str(command, :expected_context_sha256)

      cond do
        # Fail-closed на неполную команду: без явного статуса «куда» ни одно
        # правило матрицы не срабатывало, и переход разрешался с next_status "".
        # Найдено негативным тестом на неполный JSON (блокер приёмки v66.3.0).
        from not in @statuses or to not in @statuses ->
          denied(from, "INVALID_TRANSITION", 0)

        terminal?(from) ->
          code = if from == "legal_hold", do: "LEGAL_HOLD_IMMUTABLE", else: "TERMINAL_STATUS_IMMUTABLE"
          denied(from, code, 0)

        to == "broadcasted" and trusted_trust != "human_verified" ->
          denied(from, "SIGNATORY_NOT_HUMAN", 0)

        to == "broadcasted" and (not is_binary(trusted_mchd) or not hex64?(trusted_mchd)) ->
          denied(from, "MCHD_003_REQUIRED", 0)

        to == "broadcasted" and parent_legal_hold?(doc) ->
          denied(from, "PARENT_LEGAL_HOLD_BLOCKED", 0)

        to == "broadcasted" and expected != "" and
            expected != fetch_str(doc, :context_sha256, context_sha256(doc)) ->
          cumulative = fetch_num(doc, :cumulative_children_amount)
          denied(from, "CONTEXT_SHA256_MISMATCH", cumulative)

        invalid_amount?(doc) ->
          denied(from, "INVALID_AMOUNT_NEGATIVE_OR_NAN", 0)

        cumulative_violation?(doc) ->
          cumulative = fetch_num(doc, :cumulative_children_amount)
          denied(from, "UIC-IRS-30301-CUMULATIVE", cumulative)

        raw_pii?(doc) ->
          denied(from, "PII_RAW_DATA_FORBIDDEN", 0)

        true ->
          {:ok,
           %{
             allowed: true,
             next_status: to,
             reason_code: "OK",
             cumulative_children_amount: fetch_num(doc, :cumulative_children_amount),
             verdict: VerdictV1.evaluate(%{}, %{}, %{}),
             execution_plane: fetch_str(command, :execution_plane, "live_dispatch")
           }}
      end
    end
  end

  def transition(_, _), do: storage_error(:invalid_transition)

  defp denied(from, code, cumulative) do
    {:ok,
     %{
       allowed: false,
       next_status: from,
       reason_code: code,
       cumulative_children_amount: cumulative,
       verdict: VerdictV1.evaluate(nil, nil, nil)
     }}
  end

  defp build_context(doc) do
    ctx = %{
      parent_doc_id: fetch_str(doc, :parent_doc_id),
      parent_status: fetch_str(doc, :status),
      parent_amount:
        case Map.get(doc, :parent_amount) || Map.get(doc, "parent_amount") do
          nil -> fetch_num(doc, :amount)
          n -> fetch_num(%{value: n}, :value)
        end,
      parent_legal_hold: fetch_bool(doc, :parent_legal_hold) or fetch_str(doc, :status) == "legal_hold",
      active_mchd_003_fp: fetch_str(doc, :mchd_003_fp),
      children: Map.get(doc, :children) || Map.get(doc, "children", [])
    }

    ctx
    |> Map.put(:amount, fetch_num(doc, :amount))
    |> Map.put(:pii_token, fetch_str(doc, :pii_token))
    |> Map.put(
      :cumulative_children_amount,
      case Map.get(doc, :cumulative_children_amount) || Map.get(doc, "cumulative_children_amount") do
        nil ->
          Map.get(ctx, :children, [])
          |> Enum.filter(fn c -> fetch_str(c, :status, "broadcasted") == "broadcasted" end)
          |> Enum.sum_by(&fetch_num(&1, :amount))

        n when is_integer(n) ->
          n

        n ->
          fetch_num(%{value: n}, :value)
      end
    )
    |> Map.put(:context_sha256, fetch_str(doc, :context_sha256, context_sha256(ctx)))
  end

  defp backend do
    case String.downcase(System.get_env(@storage_env, "ets")) do
      "postgres" -> :postgres
      _ -> :ets
    end
  end

  defp storage_error(reason), do: {:error, reason, 503, "RegistryUnavailable"}

  defp terminal?(status), do: status in ["legal_hold", "cancelled", "superseded"]
  defp parent_legal_hold?(doc), do: fetch_bool(doc, :parent_legal_hold)

  defp invalid_amount?(doc) do
    own = Map.get(doc, :amount) || Map.get(doc, "amount", 0)
    children = Map.get(doc, :children) || Map.get(doc, "children", [])

    invalid = fn v ->
      case v do
        n when is_integer(n) and n >= 0 -> false
        n when is_float(n) and n >= 0 -> false
        _ -> true
      end
    end

    invalid.(own) or Enum.any?(children, &(invalid.(fetch_num(&1, :amount)) or fetch_num(&1, :amount) < 0))
  end

  defp cumulative_violation?(doc) do
    parent = fetch_num(doc, :parent_amount)
    cumulative = fetch_num(doc, :cumulative_children_amount)
    own = fetch_num(doc, :amount)
    parent > 0 and cumulative + own > parent
  end

  defp raw_pii?(doc) do
    token = fetch_str(doc, :pii_token)
    token != "" and not Regex.match?(~r/^pii_tok_[0-9a-f]{16,64}$/, token)
  end

  defp hex64?(s), do: Regex.match?(~r/\A[0-9a-f]{64}\z/i, s)
  defp boolean_word(true), do: "true"
  defp boolean_word(_), do: "false"

  defp fetch_num(map, key) do
    value = Map.get(map, key) || Map.get(map, Atom.to_string(key), 0)

    case value do
      n when is_integer(n) ->
        n

      n when is_float(n) ->
        if n >= 0, do: trunc(n), else: -1

      s when is_binary(s) ->
        case Integer.parse(s),
          do: (
            {n, ""} -> n
            _ -> 0
          )

      _ ->
        0
    end
  end

  defp fetch_bool(map, key) do
    value = Map.get(map, key) || Map.get(map, Atom.to_string(key), false)
    value == true or value == "true"
  end

  defp fetch_str(map, key, default \\ "")

  defp fetch_str(map, key, default) when is_atom(key) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key)) || default
  end

  defp fetch_str(map, key, default), do: Map.get(map, key) || default
end
