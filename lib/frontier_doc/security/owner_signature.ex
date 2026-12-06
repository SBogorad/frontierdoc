defmodule FrontierDoc.Security.OwnerSignature do
  @moduledoc """
  Верификация подписи человека-владельца Ed25519 (ТЗ №794, Контур 1, v66.4.1).

  Сброс KILL_SWITCH (`POST /api/security/t37/reset`) больше НЕ доверяет булеву
  полю `human_signed` из тела запроса: сброс возможен только после проверки
  Ed25519-подписи зарегистрированного ключа владельца-человека поверх
  канонического payload с nonce и timestamp (окно ±60 с против replay).
  Отсутствующая, невалидная или повторно использованная подпись — 403 fail-closed.

  Обязательные заголовки:
    * `X-Owner-Key-Id` — идентификатор ключа в реестре владельцев;
    * `X-Owner-Timestamp` — UTC ISO-8601, окно ±60 с;
    * `X-Owner-Nonce` — одноразовый (UUIDv4 / случайный hex);
    * `X-Owner-Signature` — подпись Ed25519, base64 (64 байта).

  Каноническая строка (тот же формат, что `AgentSignature.message/6`, но без
  task_id — владелец привязан к запросу, а не к задаче):
      METHOD\\nPATH\\nTIMESTAMP\\nNONCE\\nSHA256_HEX(raw_body)

  Fail-Closed коды (1 условие = 1 код, правило 6.1 №358):
    `owner_signature_required` — нет хотя бы одного обязательного заголовка;
    `owner_key_unknown`        — key_id отсутствует в реестре владельцев;
    `owner_key_revoked`        — ключ не в статусе `active` (revoked/retired);
    `owner_key_no_expiry`      — в записи нет `expires_at` (срок жизни обязателен);
    `owner_key_expiry_invalid` — `expires_at` не разбирается (нужны unix-мс или ISO-8601);
    `owner_key_expired`        — срок жизни ключа истёк (`now >= expires_at`);
    `owner_clock_skew`         — timestamp вне окна ±60 с;
    `owner_nonce_replay`       — nonce уже использовался;
    `owner_signature_invalid`  — подпись Ed25519 не сходится с каноническим payload.

  Порядок проверок важен: криптография проверяется ДО потребления nonce —
  иначе атакующий мог бы «засорять» одноразовые nonce чужими запросами с
  неверной подписью.

  Реестр владельцев-человек (первый найденный источник побеждает):
    1. Application env `:frontier_doc, :owner_keys` — список карт (инъекция
       в тестах и embed-развёртываниях); ЯВНЫЙ список — источник истины,
       включая пустой `[]` = «ключей нет» (fail-closed, аудит F3);
    2. файл из env `FRONTIERDOC_OWNER_KEYS` — JSON `{"owners": [...]}`;
    3. `/opt/frontierdoc/keys/owner_keys.json` (0600, вне репозитория —
       тот же паттерн, что реестр `AuthBusVerifier`'а шины).

  Запись реестра: `%{"owner_id", "key_id", "status", "public_key_b64", "expires_at"}`,
  где `public_key_b64` — 32-байтовый публичный ключ Ed25519 в base64, а
  `status` обязан быть ЯВНО `"active"` — отсутствие поля не считается
  активным ключом (fail-closed, аудит F2).
  Срок жизни `expires_at` (v66.5.1) обязателен и проверяется ДО криптографии:
  unix-миллисекунды или ISO-8601; ключ действителен строго до момента истечения
  (`now < expires_at`). Запись без `expires_at` отклоняется — «бессрочный» ключ
  владельца не допускается (fail-closed).
  Ключи владельца никогда не хранятся рядом с агентскими (`agent_keys.json`);
  у агентских ключей свой тип срока жизни — владелец не «агент».
  """

  @nonce_table :frontier_doc_owner_nonces
  @clock_skew_ms 60_000
  @prune_after_ms 120_000
  @default_keys_path "/opt/frontierdoc/keys/owner_keys.json"

  @doc "Заголовки протокола подписи владельца."
  @spec headers() :: [binary()]
  def headers do
    ["x-owner-key-id", "x-owner-timestamp", "x-owner-nonce", "x-owner-signature"]
  end

  @doc "Коды Fail-Closed верификации владельца."
  @spec failure_codes() :: [atom()]
  def failure_codes do
    [
      :owner_signature_required,
      :owner_key_unknown,
      :owner_key_revoked,
      :owner_key_no_expiry,
      :owner_key_expiry_invalid,
      :owner_key_expired,
      :owner_clock_skew,
      :owner_nonce_replay,
      :owner_signature_invalid
    ]
  end

  @doc "Канонический набор байт для подписи владельцем (METHOD\\nPATH\\nTS\\nNONCE\\nBODY_HASH)."
  @spec message(binary(), binary(), binary(), binary(), binary()) :: binary()
  def message(method, path, timestamp, nonce, body_hash) do
    Enum.join([method, path, timestamp, nonce, body_hash], "\n")
  end

  @doc "SHA-256 тела запроса в hex (пустое тело — хеш пустой строки)."
  @spec body_hash(binary() | nil) :: binary()
  def body_hash(body) when is_binary(body),
    do: :crypto.hash(:sha256, body) |> Base.encode16(case: :lower)

  def body_hash(_), do: body_hash("")

  @doc """
  Верификация по map заголовков. Возвращает `:ok` либо `{:error, код}` из
  `failure_codes/0`. `opts`: `:method`, `:path`, `:body_hash`, `:now_ms`,
  `:key_id` (альтернатива заголовку).
  """
  @spec verify(map(), map()) :: :ok | {:error, atom()}
  def verify(headers, opts \\ %{}) when is_map(headers) and is_map(opts) do
    key_id = field(headers, "x-owner-key-id", :key_id)
    timestamp = field(headers, "x-owner-timestamp", :timestamp)
    nonce = field(headers, "x-owner-nonce", :nonce)
    signature_b64 = field(headers, "x-owner-signature", :signature)
    method = Map.get(opts, :method, "POST")
    path = Map.get(opts, :path, "/api/security/t37/reset")
    body_hash = Map.get(opts, :body_hash, body_hash(""))
    now = Map.get(opts, :now_ms, System.system_time(:millisecond))

    with {:ok, key_id} <- require_field(key_id),
         {:ok, timestamp} <- require_field(timestamp),
         {:ok, nonce} <- require_field(nonce),
         {:ok, signature_b64} <- require_field(signature_b64),
         {:ok, owner} <- find_owner(key_id),
         {:ok, pub} <- public_key(owner),
         :ok <- check_status(owner),
         :ok <- check_expiry(owner, now),
         {:ok, ts_ms} <- parse_timestamp(timestamp),
         :ok <- check_clock(ts_ms, now),
         {:ok, sig} <- decode_signature(signature_b64),
         :ok <-
           verify_crypto(pub, sig, message(method, path, timestamp, nonce, body_hash)),
         :ok <- check_nonce(nonce) do
      :ok
    else
      {:error, code} when is_atom(code) -> {:error, code}
    end
  end

  @doc """
  Удобная обёртка для роутера: заголовки из `conn`, канонический payload по
  методу/пути запроса и сырому телу. Возвращает `:ok` либо `{:error, код}`.
  """
  @spec verify_conn(Plug.Conn.t(), binary()) :: :ok | {:error, atom()}
  def verify_conn(conn, raw_body) do
    headers =
      Map.new(headers(), fn name ->
        {name,
         case Plug.Conn.get_req_header(conn, name) do
           [value | _] -> value
           _ -> nil
         end}
      end)

    verify(headers, %{
      method: conn.method,
      path: "/" <> Enum.join(conn.path_info, "/"),
      body_hash: body_hash(raw_body)
    })
  end

  defp require_field(value) when is_binary(value) and byte_size(value) > 0, do: {:ok, value}
  defp require_field(_), do: {:error, :owner_signature_required}

  defp field(headers, header_name, opt_key) do
    case Map.get(headers, header_name) do
      value when is_binary(value) -> value
      _ -> Map.get(headers, opt_key)
    end
  end

  defp find_owner(key_id) do
    case Enum.find(registry(), &(&1["key_id"] == key_id)) do
      nil -> {:error, :owner_key_unknown}
      owner -> {:ok, owner}
    end
  end

  defp public_key(owner) do
    encoded = owner["public_key_b64"]

    case is_binary(encoded) and Base.decode64(encoded) do
      {:ok, key} when byte_size(key) == 32 -> {:ok, key}
      _ -> {:error, :owner_key_unknown}
    end
  end

  defp check_status(owner) do
    # Fail-closed: статус обязан быть ЯВНО "active". Запись без status — не
    # активный ключ (аудит v66.4.1, F2): дефолт "active" был fail-open.
    case to_string(Map.get(owner, "status")) do
      "active" -> :ok
      _ -> {:error, :owner_key_revoked}
    end
  end

  # Срок жизни ключа владельца (v66.5.1, хвост №810). Fail-closed: поле
  # `expires_at` ОБЯЗАТЕЛЬНО и обязано разбираться — ключ без срока жизни не
  # считается действующим (та же логика, что «status обязан быть явно active»).
  # Действителен строго до момента истечения: now < expires_at.
  defp check_expiry(owner, now_ms) do
    case Map.get(owner, "expires_at") do
      nil ->
        {:error, :owner_key_no_expiry}

      value ->
        case parse_expires_at(value) do
          {:ok, exp_ms} -> if now_ms < exp_ms, do: :ok, else: {:error, :owner_key_expired}
          :error -> {:error, :owner_key_expiry_invalid}
        end
    end
  end

  # Те же формы, что у X-Owner-Timestamp: unix-миллисекунды или ISO-8601.
  defp parse_expires_at(value) when is_integer(value) and value > 1_000_000_000_000,
    do: {:ok, value}

  defp parse_expires_at(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> {:ok, DateTime.to_unix(dt, :millisecond)}
      _ -> :error
    end
  end

  defp parse_expires_at(_), do: :error

  defp parse_timestamp(value) when is_integer(value) and value > 1_000_000_000_000,
    do: {:ok, value}

  defp parse_timestamp(value) when is_binary(value) do
    case DateTime.from_iso8601(value) do
      {:ok, dt, _} -> {:ok, DateTime.to_unix(dt, :millisecond)}
      _ -> {:error, :owner_clock_skew}
    end
  end

  defp parse_timestamp(_), do: {:error, :owner_clock_skew}

  defp check_clock(ts_ms, now) do
    if abs(now - ts_ms) <= @clock_skew_ms, do: :ok, else: {:error, :owner_clock_skew}
  end

  defp decode_signature(value) do
    case Base.decode64(value) do
      {:ok, sig} when byte_size(sig) == 64 -> {:ok, sig}
      _ -> {:error, :owner_signature_invalid}
    end
  end

  defp verify_crypto(pub, sig, msg) do
    if :crypto.verify(:eddsa, :none, msg, sig, [pub, :ed25519]) do
      :ok
    else
      {:error, :owner_signature_invalid}
    end
  end

  # Nonce потребляется ТОЛЬКО после успешной криптопроверки (см. порядок в verify/2).
  defp check_nonce(nonce) do
    ensure_nonce_table()
    prune_old()

    if :ets.insert_new(@nonce_table, {nonce, System.system_time(:millisecond)}) do
      :ok
    else
      {:error, :owner_nonce_replay}
    end
  end

  defp prune_old do
    cutoff = System.system_time(:millisecond) - @prune_after_ms
    :ets.select_delete(@nonce_table, [{{:"$1", :"$2"}, [{:<, :"$2", cutoff}], [true]}])
  end

  defp ensure_nonce_table do
    if :ets.whereis(@nonce_table) == :undefined do
      :ets.new(@nonce_table, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  @doc false
  # Реестр владельцев: Application env → файл из FRONTIERDOC_OWNER_KEYS →
  # /opt/frontierdoc/keys/owner_keys.json. Публичная ради тестов на источник.
  #
  # Fail-closed (аудит v66.4.1, F3): ЯВНЫЙ список в Application env (включая
  # пустой `[]` = «ключей нет») — источник истины; на файл откатываемся только
  # когда env не задан (nil). Раньше `[]` молча подменялся файлом.
  def registry do
    case Application.get_env(:frontier_doc, :owner_keys) do
      owners when is_list(owners) ->
        Enum.map(owners, &normalize_entry/1)

      _ ->
        read_owners_file(keys_path())
    end
  end

  @doc false
  def keys_path do
    case System.get_env("FRONTIERDOC_OWNER_KEYS") do
      nil -> @default_keys_path
      path -> path
    end
  end

  defp normalize_entry(entry) when is_map(entry) do
    for {key, value} <- entry, into: %{} do
      {to_string(key), value}
    end
  end

  defp read_owners_file(path) do
    with true <- is_binary(path) and path != "",
         {:ok, raw} <- File.read(path),
         {:ok, decoded} when is_map(decoded) <- Jason.decode(raw),
         owners when is_list(owners) <- Map.get(decoded, "owners", []) do
      Enum.map(owners, &normalize_entry/1)
    else
      _ -> []
    end
  rescue
    _ -> []
  end
end
