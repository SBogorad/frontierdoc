defmodule FrontierDoc.Web.IdempotencyPlug do
  @moduledoc """
  Серверная дедупликация повторных мутирующих запросов по заголовку `X-Idempotency-Key`
  (закрывает остаточное ограничение v54.2.0 из документа №114).

  Хранит ответы в локальной таблице `:ets` с ограничением TTL (по умолчанию 24 ч)
  и защитой от переполнения памяти. При повторном запросе с тем же ключом
  возвращает сохранённый ответ с заголовком `x-idempotency-replayed: true`
  без повторного создания документа.
  """

  @behaviour Plug
  import Plug.Conn

  @table :frontierdoc_idempotency_cache
  @default_ttl_sec 86_400
  @max_entries 10_000

  @impl true
  def init(opts) do
    ensure_table()

    %{
      ttl_sec: Keyword.get(opts, :ttl_sec, @default_ttl_sec),
      methods: Keyword.get(opts, :methods, ["POST", "PUT", "PATCH"])
    }
  end

  @impl true
  def call(%Plug.Conn{method: method} = conn, %{ttl_sec: ttl_sec, methods: methods}) do
    if method in methods do
      case get_req_header(conn, "x-idempotency-key") do
        [raw_key | _] ->
          key = String.trim(raw_key)

          if byte_size(key) >= 4 and byte_size(key) <= 128 do
            handle_key(conn, {method, conn.request_path, key}, ttl_sec)
          else
            conn
          end

        _ ->
          conn
      end
    else
      conn
    end
  end

  defp handle_key(conn, cache_key, ttl_sec) do
    ensure_table()
    now = System.monotonic_time(:second)

    case :ets.lookup(@table, cache_key) do
      [{^cache_key, status, content_type, resp_body, expires_at}] when expires_at > now ->
        conn
        |> put_resp_header("content-type", content_type)
        |> put_resp_header("x-idempotency-replayed", "true")
        |> send_resp(status, resp_body)
        |> halt()

      _ ->
        register_before_send(conn, fn completed_conn ->
          if completed_conn.status in 200..299 do
            maybe_evict(now)

            ct =
              case get_resp_header(completed_conn, "content-type") do
                [v | _] -> v
                _ -> "application/json; charset=utf-8"
              end

            body = IO.iodata_to_binary(completed_conn.resp_body || "")
            :ets.insert(@table, {cache_key, completed_conn.status, ct, body, now + ttl_sec})
          end

          completed_conn
        end)
    end
  end

  def clear_cache do
    ensure_table()
    :ets.delete_all_objects(@table)
    :ok
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        try do
          :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
        rescue
          ArgumentError -> @table
        end

      tid ->
        tid
    end
  end

  defp maybe_evict(now) do
    if :ets.info(@table, :size) >= @max_entries do
      :ets.select_delete(@table, [{{:_, :_, :_, :_, :"$1"}, [{:<, :"$1", now}], [true]}])
    end
  end
end
