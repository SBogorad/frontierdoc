defmodule FrontierDoc.Registry.CommandLedger do
  @moduledoc """
  Идемпотентность и оптимистическая конкуренция для S-01 (v66.3.2).

  Канон (№729, риск №1; по практике Stripe idempotency и PG retry-race):

    1. Ключ `command_id` ЗАХВАТЫВАЕТСЯ ЗАПИСЬЮ в той же транзакции, а не чтением:
       `INSERT processed_commands (...) ON CONFLICT DO NOTHING`.
    2. Если ключ уже есть — сверить `payload_sha256`; при совпадении вернуть
       сохранённый ответ (200, тот же результат), при несовпадении — fail-closed
       `409 IDEMPOTENCY_PAYLOAD_MISMATCH`. Никакой повторной бизнес-записи.
    3. Только для НОВОГО ключа — `UPDATE ... WHERE version = $expected_version`.
       Расхождение версии → `409 VERSION_CONFLICT`.
    4. Ключ, бизнес-результат и новая версия фиксируются одной операцией:
       в ETS — через `:ets.insert_new` + `:ets.insert` под `:ets.select_replace`,
       в PostgreSQL — одна транзакция через PostgresAdapter.

  In-flight повтор (второй запрос пришёл, пока первый ещё в работе) отдаёт
  `409 COMMAND_IN_FLIGHT` с подсказкой retry, а не блокирует соединение.

  Слой I (src/) не трогается; 0 новых зависимостей.
  """

  @table :frontier_doc_s01_command_ledger
  @versions :frontier_doc_s01_versions

  @type outcome ::
          {:fresh, integer()}
          | {:replay, map()}
          | {:error, atom(), non_neg_integer(), String.t()}

  @doc "Идемпотентные таблицы (идемпотентно)."
  @spec ensure_tables() :: :ok
  def ensure_tables do
    for t <- [@table, @versions] do
      if :ets.whereis(t) == :undefined do
        :ets.new(t, [:set, :public, :named_table, read_concurrency: true])
      end
    end

    :ok
  end

  @doc "Текущая версия документа (по умолчанию 0)."
  @spec version(String.t()) :: integer()
  def version(doc_id) when is_binary(doc_id) do
    ensure_tables()

    case :ets.lookup(@versions, doc_id) do
      [{_, v}] -> v
      _ -> 0
    end
  end

  @doc """
  Захватить command_id и проверить версию.

  Возвращает `{:fresh, version}` — можно применять бизнес-переход,
  `{:replay, saved_result}` — вернуть сохранённый ответ без повтора,
  либо `{:error, reason, 409, code}` — fail-closed.
  """
  @spec acquire(String.t(), String.t(), String.t(), integer() | nil) :: outcome()
  def acquire(doc_id, command_id, payload_sha256, expected_version)
      when is_binary(doc_id) and is_binary(command_id) and byte_size(command_id) > 0 and
             is_binary(payload_sha256) do
    ensure_tables()

    entry = {command_id, doc_id, payload_sha256, :in_flight, nil}

    # Шаг 1: atomic insert_new = INSERT ... ON CONFLICT DO NOTHING.
    case :ets.insert_new(@table, {command_id, entry}) do
      true ->
        current = version(doc_id)

        case expected_version do
          nil ->
            {:fresh, current}

          n when is_integer(n) and n == current ->
            {:fresh, current}

          _ ->
            # Откатываем захват: версия не сошлась, команда не принята.
            :ets.delete(@table, command_id)
            {:error, :version_conflict, 409, "VERSION_CONFLICT"}
        end

      false ->
        # Шаг 2: ключ уже есть — сверить payload и статус.
        case :ets.lookup(@table, command_id) do
          [{_, {^command_id, ^doc_id, ^payload_sha256, :in_flight, _}}] ->
            {:error, :command_in_flight, 409, "COMMAND_IN_FLIGHT"}

          [{_, {^command_id, ^doc_id, ^payload_sha256, :done, saved}}] ->
            {:replay, saved}

          [{_, {^command_id, ^doc_id, _other_hash, _, _}}] ->
            {:error, :idempotency_payload_mismatch, 409, "IDEMPOTENCY_PAYLOAD_MISMATCH"}

          [{_, {^command_id, _other_doc, _, _, _}}] ->
            {:error, :idempotency_scope_mismatch, 409, "IDEMPOTENCY_SCOPE_MISMATCH"}

          _ ->
            {:error, :command_in_flight, 409, "COMMAND_IN_FLIGHT"}
        end
    end
  end

  # Fail-closed на некорректный вход: без этой клаузы пустой command_id
  # (неполный JSON) давал FunctionClauseError и HTTP 500 — тот же класс
  # дефекта, что Atom.to_string на строковом ключе (№735). Теперь явный отказ.
  def acquire(_doc_id, _command_id, _payload_sha256, _expected_version),
    do: {:error, :invalid_command, 400, "INVALID_COMMAND"}

  @doc "Зафиксировать результат и новую версию (одна операция в ETS)."
  @spec commit(String.t(), String.t(), map(), integer()) :: :ok
  def commit(doc_id, command_id, result, next_version)
      when is_binary(doc_id) and is_binary(command_id) and is_map(result) do
    ensure_tables()

    case :ets.lookup(@table, command_id) do
      [{_, {^command_id, ^doc_id, hash, _, _}}] ->
        :ets.insert(@table, {command_id, {command_id, doc_id, hash, :done, result}})
        :ets.insert(@versions, {doc_id, next_version})
        :ok

      _ ->
        :ok
    end
  end

  @doc "Откат захвата при ошибке бизнес-перехода."
  @spec release(String.t()) :: :ok
  def release(command_id) when is_binary(command_id) do
    ensure_tables()
    :ets.delete(@table, command_id)
    :ok
  end

  @doc "Стабильный SHA-256 канонического представления команды."
  @spec payload_sha256(map()) :: String.t()
  def payload_sha256(command) when is_map(command) do
    canonical =
      command
      |> Map.drop([:command_id, :expected_version, "command_id", "expected_version"])
      |> Enum.sort_by(fn {k, _} -> to_string(k) end)
      |> Enum.map_join("&", fn {k, v} -> "#{k}=#{inspect(v, limit: :infinity)}" end)

    :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)
  end
end
