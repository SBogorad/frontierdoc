defmodule FrontierDoc.Registry.PostgresCommandStore do
  @moduledoc """
  PostgreSQL ACID-бэкенд для S-01 CommandLedger (v66.3.2).

  Строго по контракту «Архимеда» №743
  (s01_command_ledger_and_worm_anchor_v1), transaction_order 1–5:

    1. INSERT processed_commands ... ON CONFLICT DO NOTHING (захват ключа записью).
    2. Конфликт → сверка doc_id / payload_sha256 / status → 409 или 200 replay.
    3. Свежий ключ + expected_version → сверка entity_versions.version.
    4. Домен-переход и bump entity_versions.version = version + 1.
    5. UPDATE processed_commands.status='committed' + response_json, ОДИН COMMIT.

  Вызов `transition_fun` получает已經 захваченный tx и выполняет S-01
  домен-переход + SUPERSEDED через PostgresAdapter внутри той же транзакции.
  При любой недоступности БД — fail-closed
  `{:error, :postgres_unavailable, 503, "RegistryUnavailable"}`.
  """

  alias FrontierDoc.Storage.Adapter.PostgresAdapter

  @type outcome ::
          {:ok, map()}
          | {:error, atom(), non_neg_integer(), String.t()}

  @doc "SQL-миграция применяется отдельно (priv/repo/migrations/…)."
  @spec available?() :: boolean()
  def available? do
    PostgresAdapter.driver_available?() and is_binary(System.get_env("DATABASE_URL"))
  end

  @doc """
  Выполнить идемпотентный переход в одной ACID-транзакции.

  `transition_fun.(tx, ctx)` должен вернуть `{:ok, result_map}` или
  `{:error, reason}`, где result_map — ответ S-01 (allowed/reason_code/…).
  """
  @spec run(String.t(), String.t(), String.t(), integer() | nil, fun()) :: outcome()
  def run(doc_id, command_id, payload_sha256, expected_version, transition_fun)
      when is_binary(doc_id) and is_binary(command_id) and is_binary(payload_sha256) and
             is_function(transition_fun, 2) do
    case checkout() do
      {:ok, conn} ->
        result =
          Postgrex.transaction(
            conn,
            fn tx ->
              # 1. Захват ключа записью (ON CONFLICT DO NOTHING).
              insert =
                query(
                  tx,
                  """
                  INSERT INTO processed_commands (command_id, doc_id, payload_sha256, status)
                  VALUES ($1, $2, $3, 'in_flight')
                  ON CONFLICT (command_id) DO NOTHING
                  """,
                  [command_id, doc_id, payload_sha256]
                )

              case insert do
                # ON CONFLICT DO NOTHING: INSERT → num_rows=1, конфликт → 0
                # (Postgrex отдаёт rows=nil для INSERT без RETURNING).
                {:ok, %{num_rows: n}} when n > 0 ->
                  fresh_path(tx, doc_id, command_id, expected_version, transition_fun)

                {:ok, %{num_rows: 0}} ->
                  replay_path(tx, doc_id, command_id, payload_sha256)

                {:error, reason} ->
                  {:error, reason}
              end
            end,
            timeout: 15_000
          )

        normalize(result)

      {:error, reason} ->
        {:error, reason, 503, "RegistryUnavailable"}
    end
  end

  def run(_, _, _, _, _), do: unavailable()

  defp checkout do
    cond do
      not PostgresAdapter.driver_available?() -> {:error, :postgres_unavailable}
      is_nil(System.get_env("DATABASE_URL")) -> {:error, :postgres_unavailable}
      Process.whereis(FrontierDoc.PostgresPool) != nil -> {:ok, FrontierDoc.PostgresPool}
      true -> {:error, :postgres_unavailable}
    end
  end

  defp fresh_path(tx, doc_id, command_id, expected_version, transition_fun) do
    current = version(tx, doc_id)

    if is_integer(expected_version) and expected_version != current do
      # 3. Расхождение версии → освободить ключ для повтора.
      query(tx, "DELETE FROM processed_commands WHERE command_id = $1", [command_id])
      {:error, :version_conflict, 409, "VERSION_CONFLICT"}
    else
      # 4. Домен-переход внутри той же транзакции.
      case transition_fun.(tx, %{doc_id: doc_id, version: current}) do
        {:ok, result} ->
          next = current + 1
          upsert_version(tx, doc_id, next)

          # 5. Фиксация ответа в той же транзакции.
          query(
            tx,
            """
            UPDATE processed_commands
               SET status = 'committed', result_version = $2,
                   saved_reason_code = $3, response_json = $4
             WHERE command_id = $1
            """,
            [command_id, next, to_string(Map.get(result, :reason_code, "OK")), Jason.encode!(result)]
          )

          {:ok, Map.put(result, :new_version, next)}

        {:error, reason} ->
          query(tx, "DELETE FROM processed_commands WHERE command_id = $1", [command_id])
          {:error, reason}
      end
    end
  end

  defp replay_path(tx, doc_id, command_id, payload_sha256) do
    case query(
           tx,
           """
           SELECT doc_id, payload_sha256, status, result_version, saved_reason_code, response_json
             FROM processed_commands WHERE command_id = $1
           """,
           [command_id]
         ) do
      {:ok, %{rows: [[stored_doc, stored_hash, status, result_version, reason, json]]}} ->
        cond do
          stored_doc != doc_id ->
            {:error, :idempotency_scope_mismatch, 409, "IDEMPOTENCY_SCOPE_MISMATCH"}

          String.trim(stored_hash) != payload_sha256 ->
            {:error, :idempotency_payload_mismatch, 409, "IDEMPOTENCY_PAYLOAD_MISMATCH"}

          status == "in_flight" ->
            {:error, :command_in_flight, 409, "COMMAND_IN_FLIGHT"}

          true ->
            result =
              case json do
                nil ->
                  %{reason_code: reason}

                other ->
                  case Jason.decode(other) do
                    {:ok, map} -> map
                    _ -> %{reason_code: reason}
                  end
              end

            {:ok,
             result
             |> Map.put("idempotent_replay", true)
             |> Map.put(:new_version, result_version)}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp version(tx, doc_id) do
    case query(tx, "SELECT version FROM entity_versions WHERE doc_id = $1", [doc_id]) do
      {:ok, %{rows: [[v]]}} -> v
      _ -> 0
    end
  end

  defp upsert_version(tx, doc_id, next) do
    query(
      tx,
      """
      INSERT INTO entity_versions (doc_id, version) VALUES ($1, $2)
      ON CONFLICT (doc_id) DO UPDATE SET version = $2, updated_at = now()
      """,
      [doc_id, next]
    )
  end

  defp query(conn, sql, params), do: Postgrex.query(conn, sql, params)

  defp normalize({:ok, outcome}) when is_tuple(outcome), do: outcome
  defp normalize({:ok, value}), do: {:ok, value}

  defp normalize({:error, reason, status, code}) when is_integer(status),
    do: {:error, reason, status, code}

  defp normalize({:error, reason}), do: {:error, reason, 503, "RegistryUnavailable"}
  defp normalize(_), do: unavailable()

  defp unavailable, do: {:error, :postgres_unavailable, 503, "RegistryUnavailable"}
end
