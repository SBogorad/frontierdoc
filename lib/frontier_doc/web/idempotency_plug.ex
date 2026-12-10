defmodule FrontierDoc.Web.IdempotencyPlug do
  @moduledoc """
  Серверная дедупликация повторных мутирующих запросов по заголовку `X-Idempotency-Key`.

  SEC-IDEM-01 (2026-12-10): ключ кэша включает аутентифицированного Subject,
  method, path, сам ключ и SHA-256 канонического тела. Повтор (replay) отдаёт
  сохранённый ответ только при том же Subject и том же теле; другой Subject или
  другое тело не подавляют мутацию. Ограничение памяти — жёсткий LRU/oldest cap
  (`max_entries`, по умолчанию 10 000), работающий независимо от TTL.
  """

  @behaviour Plug
  import Plug.Conn

  @table :frontierdoc_idempotency_cache
  @lru :frontierdoc_idempotency_lru
  @default_ttl_sec 86_400
  @max_entries 10_000

  @impl true
  def init(opts) do
    ensure_table()

    %{
      ttl_sec: Keyword.get(opts, :ttl_sec, @default_ttl_sec),
      max_entries: Keyword.get(opts, :max_entries, @max_entries),
      methods: Keyword.get(opts, :methods, ["POST", "PUT", "PATCH"])
    }
  end

  @impl true
  def call(%Plug.Conn{method: method} = conn, %{ttl_sec: ttl_sec, methods: methods} = opts) do
    if method in methods do
      case get_req_header(conn, "x-idempotency-key") do
        [raw_key | _] ->
          key = String.trim(raw_key)

          if byte_size(key) >= 4 and byte_size(key) <= 128 do
            handle_key(conn, cache_key(conn, key), ttl_sec, Map.get(opts, :max_entries, @max_entries))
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

  @doc "Ключ кэша: Subject + method + path + X-Idempotency-Key + SHA-256 тела."
  def cache_key(conn, idempotency_key) do
    subject = conn.assigns[:authenticated_subject] || conn.assigns[:authenticated_role] || "unauthenticated"

    {
      to_string(subject),
      conn.method,
      conn.request_path,
      idempotency_key,
      body_sha256(conn)
    }
  end

  defp handle_key(conn, key, ttl_sec, max_entries) do
    ensure_table()
    now = System.monotonic_time(:second)

    case :ets.lookup(@table, key) do
      [{^key, seq, status, content_type, resp_body, expires_at}] when expires_at > now ->
        touch(key, seq)

        conn
        |> put_resp_header("content-type", content_type)
        |> put_resp_header("x-idempotency-replayed", "true")
        |> send_resp(status, resp_body)
        |> halt()

      _ ->
        register_before_send(conn, fn completed_conn ->
          if completed_conn.status in 200..299 do
            store(key, completed_conn, ttl_sec, max_entries, now)
          end

          completed_conn
        end)
    end
  end

  defp store(key, conn, ttl_sec, max_entries, now) do
    ensure_table()
    seq = System.unique_integer([:positive, :monotonic])

    ct =
      case get_resp_header(conn, "content-type") do
        [v | _] -> v
        _ -> "application/json; charset=utf-8"
      end

    body = IO.iodata_to_binary(conn.resp_body || "")
    :ets.insert(@table, {key, seq, conn.status, ct, body, now + ttl_sec})
    :ets.insert(@lru, {seq, key})
    trim_to_cap(max_entries)
  end

  # LRU: на replay обновляем порядок, чтобы часто используемые записи не вытеснялись.
  defp touch(key, seq) do
    :ets.delete(@lru, seq)
    :ets.insert(@lru, {System.unique_integer([:positive, :monotonic]), key})
  end

  defp trim_to_cap(max_entries) when is_integer(max_entries) and max_entries > 0 do
    ensure_table()

    if :ets.info(@lru, :size) >= max_entries do
      case :ets.first(@lru) do
        :"$end_of_table" ->
          :ok

        oldest_seq ->
          case :ets.lookup(@lru, oldest_seq) do
            [{^oldest_seq, key}] ->
              :ets.delete(@table, key)
              :ets.delete(@lru, oldest_seq)
              trim_to_cap(max_entries)

            _ ->
              :ets.delete(@lru, oldest_seq)
              trim_to_cap(max_entries)
          end
      end
    else
      :ok
    end
  end

  defp trim_to_cap(_), do: :ok

  @doc "Полная очистка кэша (используется тестами)."
  def clear_cache do
    ensure_table()
    :ets.delete_all_objects(@table)
    :ets.delete_all_objects(@lru)
    :ok
  end

  defp ensure_table do
    ensure_one(@table, [:named_table, :public, :set, read_concurrency: true])
    ensure_one(@lru, [:named_table, :public, :ordered_set])
  end

  defp ensure_one(table, opts) do
    case :ets.whereis(table) do
      :undefined ->
        try do
          :ets.new(table, opts)
        rescue
          ArgumentError -> table
        end

      tid ->
        tid
    end
  end

  # SHA-256 канонического тела: для JSON- тел порядок ключей не влияет на hash,
  # для multipart/сырых тел используется прочитанное роутером raw_body.
  defp body_sha256(conn) do
    body =
      case conn.assigns[:raw_body] do
        raw when is_binary(raw) -> raw
        _ -> canonical_json(conn.body_params)
      end

    :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
  end

  defp canonical_json(%Plug.Conn.Unfetched{}), do: ""

  defp canonical_json(%{} = map) do
    body =
      map
      |> Enum.map(fn {key, value} -> {to_string(key), canonical_json(value)} end)
      |> Enum.sort_by(fn {key, _} -> key end)
      |> Enum.map(fn {key, value} -> Jason.encode!(key) <> ":" <> value end)
      |> Enum.join(",")

    "{" <> body <> "}"
  end

  defp canonical_json(list) when is_list(list) do
    list |> Enum.map(&canonical_json/1) |> Enum.join(",") |> then(&("[" <> &1 <> "]"))
  end

  defp canonical_json(value), do: Jason.encode!(value)
end
