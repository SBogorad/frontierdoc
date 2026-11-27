defmodule FrontierDoc.Security.AgentSignature do
  @moduledoc """
  Проверка технической подписи агента (KYA — Know Your Agent), решение №358.

  Заголовки: `X-Agent-Id`, `X-Agent-Signature` (base64 Ed25519),
  `X-Agent-Timestamp` (UTC ISO8601 или unix-ms). Подписывается канонический
  набор байт `METHOD\nPATH\nSHA256(body)\ntimestamp` — детерминированный,
  без чтения текста запроса повторно.

  Три статуса ключа (№352/№354/№358):
    * `active` — новые подписи разрешены;
    * `retired` — новые подписи **запрещены**, публичный ключ сохраняется
      навсегда для проверки исторического Merkle WAL;
    * `revoked` — мгновенный KILL_SWITCH (PRT-F03).

  Источник публичных ключей — существующий `config/agent_keys.json`; он не
  изменяется. Дополнительные поля (`expires_at`, `status`, `grace_until`) читаются
  из опционального `config/agent_kya_v1.json`, если файл присутствует.

  Юридическая подпись здесь не проверяется и не заменяется: `SIGNATORY_NOT_HUMAN`
  остаётся в силе, подпись агента подтверждает только авторство и целостность
  технического действия.
  """

  @replay_table :frontier_doc_agent_signatures
  @replay_window_ms 300_000
  @grace_window_ms 7 * 24 * 60 * 60 * 1000

  @doc "Канонический список заголовков, который читает plug."
  @spec headers() :: [binary()]
  def headers, do: ["x-agent-id", "x-agent-signature", "x-agent-timestamp"]

  @doc "Операции, для которых подпись и запись в Merkle WAL обязательны (№358 разд. 1.1)."
  @spec signed_operation?(binary()) :: boolean()
  def signed_operation?(path) when is_binary(path) do
    Enum.any?(
      [
        "/api/documents/",
        "/api/dispatch",
        "/api/acknowledge",
        "/api/agent/draft",
        "/api/olap/slices",
        "/api/simulation/monte_carlo_twin",
        "/api/verdicts/",
        "/api/exports/",
        "/api/audit/",
        "/api/security/"
      ],
      &String.starts_with?(path, &1)
    )
  end

  def signed_operation?(_), do: false

  @doc """
  Проверка подписи. Возвращает `:ok`, `{:error, reason}` или `{:kill_switch, :prt_f03}`.
  """
  @spec verify(binary(), binary(), binary(), binary(), binary(), binary()) ::
          :ok | {:error, atom()} | {:kill_switch, atom()}
  def verify(agent_id, signature_b64, timestamp, method, path, body_hash)
      when is_binary(agent_id) and is_binary(signature_b64) and is_binary(timestamp) and
             is_binary(method) and is_binary(path) and is_binary(body_hash) do
    with {:ok, agent} <- find_agent(agent_id),
         {:ok, ts_ms} <- parse_timestamp(timestamp),
         {:ok, pub_key} <- public_key(agent),
         # Статус проверяем до свежести: retired-ключ обязан верифицировать
         # исторический WAL со старой подписью (№358 разд. 1.1).
         {:ok, _status} <- check_status(agent, ts_ms),
         :ok <- check_freshness(ts_ms, status_of(agent)),
         {:ok, signature} <- decode_signature(signature_b64) do
      case verify_crypto(pub_key, signature, message(method, path, body_hash, timestamp)) do
        :ok -> check_replay(agent_id, signature_b64, ts_ms)
        {:error, _} = error -> error
      end
    end
  end

  def verify(_, _, _, _, _, _), do: {:error, :malformed_headers}

  @doc "Канонический набор байт для подписи."
  @spec message(binary(), binary(), binary(), binary()) :: binary()
  def message(method, path, body_hash, timestamp) do
    method <> "\n" <> path <> "\n" <> body_hash <> "\n" <> timestamp
  end

  @doc "SHA-256 тела запроса в hex (пустое тело — хеш пустой строки)."
  @spec body_hash(binary() | nil) :: binary()
  def body_hash(body) when is_binary(body) do
    :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
  end

  def body_hash(_), do: :crypto.hash(:sha256, "") |> Base.encode16(case: :lower)

  defp find_agent(agent_id) do
    case registry() |> Enum.find(&(&1["agent_id"] == agent_id or &1[:agent_id] == agent_id)) do
      nil -> {:error, :unknown_agent}
      agent -> {:ok, agent}
    end
  end

  defp public_key(agent) do
    encoded = Map.get(agent, "public_key_b64", Map.get(agent, :public_key_b64))

    case is_binary(encoded) and Base.decode64(encoded) do
      {:ok, key} when byte_size(key) == 32 -> {:ok, key}
      _ -> {:error, :invalid_public_key}
    end
  end

  defp check_status(agent, ts_ms) do
    status = status_of(agent)
    now = System.system_time(:millisecond)

    cond do
      status == "revoked" ->
        {:kill_switch, :prt_f03}

      status == "retired" ->
        # Исторический WAL проверяется только до даты перевода ключа в retired.
        # Без `retired_at` подпись считается новой и запрещается.
        case parse_timestamp_value(Map.get(agent, "retired_at", Map.get(agent, :retired_at))) do
          {:ok, retired_at} when ts_ms <= retired_at -> {:ok, status}
          _ -> {:error, :retired_key}
        end

      status == "active" and expired?(agent, now, ts_ms) ->
        {:error, :key_expired}

      status == "active" ->
        {:ok, status}

      true ->
        {:error, :invalid_key_status}
    end
  end

  defp expired?(agent, now, ts_ms) do
    case parse_timestamp_value(Map.get(agent, "expires_at", Map.get(agent, :expires_at))) do
      {:ok, expires} ->
        ts_ms > expires or now > expires + grace_window_ms(agent)

      :error ->
        false
    end
  end

  defp grace_window_ms(agent) do
    case Map.get(agent, "grace_window_ms", Map.get(agent, :grace_window_ms)) do
      n when is_integer(n) and n > 0 -> n
      _ -> @grace_window_ms
    end
  end

  defp parse_timestamp(value) do
    case parse_timestamp_value(value) do
      {:ok, ms} -> {:ok, ms}
      :error -> {:error, :invalid_timestamp}
    end
  end

  defp parse_timestamp_value(n) when is_integer(n) and n > 1_000_000_000_000, do: {:ok, n}

  defp parse_timestamp_value(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} ->
        {:ok, DateTime.to_unix(dt, :millisecond)}

      _ ->
        case Integer.parse(value),
          do: (
            {n, _} -> {:ok, n}
            :error -> :error
          )
    end
  end

  defp parse_timestamp_value(_), do: :error

  defp status_of(agent) do
    to_string(Map.get(agent, "status", Map.get(agent, :status, "active")))
  end

  defp check_freshness(_ts_ms, "retired"), do: :ok

  defp check_freshness(ts_ms, _status) do
    drift = abs(System.system_time(:millisecond) - ts_ms)

    if drift <= @replay_window_ms, do: :ok, else: {:error, :stale_timestamp}
  end

  defp decode_signature(value) do
    case Base.decode64(value) do
      {:ok, sig} when byte_size(sig) == 64 -> {:ok, sig}
      _ -> {:error, :invalid_signature}
    end
  end

  defp verify_crypto(pub, sig, message) do
    if :crypto.verify(:eddsa, :none, message, sig, [pub, :ed25519]) do
      :ok
    else
      {:error, :signature_mismatch}
    end
  end

  defp check_replay(agent_id, signature, ts_ms) do
    ensure_table()
    key = {agent_id, signature}

    case :ets.insert_new(@replay_table, {key, ts_ms}) do
      true -> :ok
      false -> {:error, :replayed}
    end
  end

  defp ensure_table do
    if :ets.whereis(@replay_table) == :undefined do
      :ets.new(@replay_table, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  defp registry do
    base = config_path("agent_keys.json") |> read_json([])
    extra = config_path("agent_kya_v1.json") |> read_json([])
    agents = Map.get(base, "agents", [])
    extra_agents = Map.get(extra, "agents", [])

    Enum.map(agents, fn agent ->
      id = Map.get(agent, "agent_id", Map.get(agent, :agent_id))

      case Enum.find(extra_agents, &(Map.get(&1, "agent_id", Map.get(&1, :agent_id)) == id)) do
        nil -> agent
        extra_agent -> Map.merge(agent, extra_agent)
      end
    end)
  end

  defp read_json(path, fallback) do
    case File.read(path) do
      {:ok, raw} -> Jason.decode!(raw)
      {:error, _} -> fallback
    end
  rescue
    _ -> fallback
  end

  defp config_path(name) do
    app_config = Path.join(Application.app_dir(:frontier_doc, "config"), name)

    if File.exists?(app_config) do
      app_config
    else
      # Исходное дерево (dev/test) и unpacked release: config/ лежит в корне проекта.
      Path.join(File.cwd!(), Path.join("config", name))
    end
  end
end
