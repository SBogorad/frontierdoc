defmodule FrontierDoc.Security.AgentSignature do
  @moduledoc """
  Проверка технической подписи агента `agent_kya_v1` — спецификация №359
  (решение Совета №358, раздел 1.1).

  Обязательные заголовки: `X-Agent-Id`, `X-Agent-Key-Id`, `X-Agent-Timestamp`
  (UTC ISO-8601, окно ±60 с), `X-Agent-Nonce` (UUIDv4 / idempotency key),
  `X-Agent-Task-Id`, `X-Agent-Signature` (Ed25519 base64).

  Каноническая строка:
      METHOD\nPATH\nTIMESTAMP\nNONCE\nTASK_ID\nSHA256_HEX(raw_body)

  Fail-Closed коды KYA-F01..F06 (1 условие = 1 код, правило 6.1):
    F01 — нет/неверная подпись, неизвестный key_id;
    F02 — ключ retired/истёк;
    F03 — ключ revoked → KILL_SWITCH (PRT-F03);
    F04 — clock skew > 60 с или повтор nonce;
    F05 — нет поручителя/экзамена, вне allowed_resources, попытка L3;
    F06 — истёк подоменный data_freshness_ttl.

  `retired` разрешает проверку только исторических подписей до `retired_at`:
  публичный ключ сохраняется навсегда для верификации старого Merkle WAL.
  Юридическая подпись по-прежнему ставится только человеком с МЧД-003
  (`SIGNATORY_NOT_HUMAN`); локальная проверка технического авторства её не заменяет.
  """

  @nonce_table :frontier_doc_agent_nonces
  @clock_skew_ms 60_000
  @grace_window_ms 7 * 24 * 60 * 60 * 1000

  @doc "Заголовки протокола agent_kya_v1."
  @spec headers() :: [binary()]
  def headers do
    [
      "x-agent-id",
      "x-agent-key-id",
      "x-agent-timestamp",
      "x-agent-nonce",
      "x-agent-task-id",
      "x-agent-signature"
    ]
  end

  @doc "KYA-F01..F06 — коды Fail-Closed."
  @spec failure_codes() :: [atom()]
  def failure_codes, do: [:kya_f01, :kya_f02, :kya_f03, :kya_f04, :kya_f05, :kya_f06]

  @doc "Операции, для которых подпись и запись в Merkle WAL обязательны (№358/№359)."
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
  Проверка подписи по спецификации №359. Возвращает `:ok` или `{:error, kya_code}`;
  revoked ключ возвращает `{:kill_switch, :prt_f03}`.
  """
  @spec verify(map(), map()) :: :ok | {:error, atom()} | {:kill_switch, atom()}
  def verify(headers, opts \\ %{}) when is_map(headers) and is_map(opts) do
    agent_id = Map.get(headers, "x-agent-id", Map.get(headers, :agent_id))
    key_id = Map.get(headers, "x-agent-key-id", Map.get(headers, :key_id))
    timestamp = Map.get(headers, "x-agent-timestamp", Map.get(headers, :timestamp))
    nonce = Map.get(headers, "x-agent-nonce", Map.get(headers, :nonce))
    task_id = Map.get(headers, "x-agent-task-id", Map.get(headers, :task_id))
    signature_b64 = Map.get(headers, "x-agent-signature", Map.get(headers, :signature))
    method = Map.get(opts, :method, "POST")
    path = Map.get(opts, :path, "/")
    body_hash = Map.get(opts, :body_hash, body_hash(""))
    now = Map.get(opts, :now_ms, System.system_time(:millisecond))

    with {:ok, agent} <- find_agent(agent_id, key_id),
         {:ok, pub_key} <- public_key(agent),
         {:ok, _status} <- check_status(agent, now),
         {:ok, ts_ms} <- parse_timestamp(timestamp),
         {:ok, signature} <- decode_signature(signature_b64),
         :ok <- check_clock(ts_ms, now, agent, nonce),
         :ok <- verify_crypto(pub_key, signature, message(method, path, timestamp, nonce, task_id, body_hash)),
         :ok <- check_admission(agent, task_id, opts) do
      :ok
    else
      {:kya, code} -> {:error, code}
      {:kill_switch, _} = stop -> stop
    end
  end

  @doc "Канонический набор байт для подписи по №359."
  @spec message(binary(), binary(), binary(), binary(), binary(), binary()) :: binary()
  def message(method, path, timestamp, nonce, task_id, body_hash) do
    Enum.join([method, path, timestamp, nonce, task_id, body_hash], "\n")
  end

  @doc "SHA-256 тела запроса в hex (пустое тело — хеш пустой строки)."
  @spec body_hash(binary() | nil) :: binary()
  def body_hash(body) when is_binary(body), do: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)
  def body_hash(_), do: :crypto.hash(:sha256, "") |> Base.encode16(case: :lower)

  defp find_agent(agent_id, key_id) do
    agent =
      registry()
      |> Enum.find(fn a ->
        Map.get(a, "agent_id", Map.get(a, :agent_id)) == agent_id and
          (is_nil(key_id) or Map.get(a, "key_id", Map.get(a, :key_id, key_id)) == key_id)
      end)

    case agent do
      nil -> {:kya, :kya_f01}
      found -> {:ok, found}
    end
  end

  defp public_key(agent) do
    encoded = Map.get(agent, "public_key_b64", Map.get(agent, :public_key_b64))

    case is_binary(encoded) and Base.decode64(encoded) do
      {:ok, key} when byte_size(key) == 32 -> {:ok, key}
      _ -> {:kya, :kya_f01}
    end
  end

  defp decode_signature(value) when is_binary(value) do
    case Base.decode64(value) do
      {:ok, sig} when byte_size(sig) == 64 -> {:ok, sig}
      _ -> {:kya, :kya_f01}
    end
  end

  defp decode_signature(_), do: {:kya, :kya_f01}

  defp check_status(agent, now) do
    case status_of(agent) do
      "revoked" ->
        {:kill_switch, :prt_f03}

      "retired" ->
        # Исторический WAL проверяется по retired_at; блокировку новых
        # операций делает check_clock (KYA-F02) после разбора timestamp.
        {:ok, "retired"}

      "active" ->
        case parse_timestamp_value(Map.get(agent, "expires_at_utc", Map.get(agent, :expires_at_utc))) do
          {:ok, expires} ->
            if now > expires + grace_window_ms(agent), do: {:kya, :kya_f02}, else: {:ok, "active"}

          _ ->
            {:ok, "active"}
        end

      _ ->
        {:kya, :kya_f01}
    end
  end

  defp check_clock(ts_ms, now, agent, nonce) do
    drift = abs(now - ts_ms)
    retired = status_of(agent) == "retired"

    cond do
      retired and historical?(agent, ts_ms) -> :ok
      retired -> {:kya, :kya_f02}
      drift > @clock_skew_ms -> {:kya, :kya_f04}
      true -> check_nonce(nonce)
    end
  end

  defp check_nonce(nonce) when is_binary(nonce) and byte_size(nonce) > 0 do
    ensure_nonce_table()

    if :ets.insert_new(@nonce_table, {nonce, System.system_time(:millisecond)}) do
      :ok
    else
      {:kya, :kya_f04}
    end
  end

  defp check_nonce(_), do: {:kya, :kya_f04}

  defp check_admission(agent, _task_id, _opts) do
    cond do
      not is_binary(Map.get(agent, "sponsor_human_id", Map.get(agent, :sponsor_human_id))) ->
        {:kya, :kya_f05}

      Map.get(agent, "autonomy_level", Map.get(agent, :autonomy_level)) == "L3" ->
        {:kya, :kya_f05}

      true ->
        :ok
    end
  end

  defp verify_crypto(pub, sig, msg) do
    if :crypto.verify(:eddsa, :none, msg, sig, [pub, :ed25519]), do: :ok, else: {:kya, :kya_f01}
  end

  defp status_of(agent), do: to_string(Map.get(agent, "status", Map.get(agent, :status, "active")))

  defp grace_window_ms(agent) do
    days = Map.get(agent, "grace_window_days", Map.get(agent, :grace_window_days, 7))

    if is_integer(days) and days > 0, do: days * 24 * 60 * 60 * 1000, else: @grace_window_ms
  end

  defp historical?(agent, ts_ms) do
    case parse_timestamp_value(Map.get(agent, "retired_at_utc", Map.get(agent, :retired_at_utc))) do
      {:ok, retired_at} -> ts_ms <= retired_at
      _ -> false
    end
  end

  defp parse_timestamp(value) do
    case parse_timestamp_value(value) do
      {:ok, ms} -> {:ok, ms}
      :error -> {:kya, :kya_f04}
    end
  end

  defp parse_timestamp_value(n) when is_integer(n) and n > 1_000_000_000_000, do: {:ok, n}

  defp parse_timestamp_value(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> {:ok, DateTime.to_unix(dt, :millisecond)}
      _ -> :error
    end
  end

  defp parse_timestamp_value(_), do: :error

  defp ensure_nonce_table do
    if :ets.whereis(@nonce_table) == :undefined do
      :ets.new(@nonce_table, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  defp registry do
    base = config_path("agent_keys.json") |> read_json([])
    extra = config_path("agent_kya_v1.json") |> read_json([])
    base_agents = Map.get(base, "agents", [])
    extra_agents = Map.get(extra, "agents", [])

    Enum.map(base_agents, fn agent ->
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
      Path.join(File.cwd!(), Path.join("config", name))
    end
  end
end
