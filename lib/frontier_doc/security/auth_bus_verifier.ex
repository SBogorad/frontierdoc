defmodule FrontierDoc.Security.AuthBusVerifier do
  @moduledoc """
  v66.1.1 (решение «Эгиды» №567): авторизация событий шины `auth_bus_v1` на BEAM.

  Поверх `VerdictV1`: любая недоступность/невалидность → `:unavailable` и fail-closed
  503 `KeyRegistryUnavailable` (никакой деградации в 200 OK).

  Порядок проверки (зафиксирован Эгидой №567, поправка Hermes №562):
    1. X-Timestamp в окне ±60 с — **до** чтения реестра ключей (иначе oracle по времени);
    2. реестр ключей прочитан и валиден, иначе 503;
    3. `status == "active"`, `now < expires_at`;
    4. BUS-06: `fingerprint_sha256` **вычислен из ed25519_pub_b64**, а не взят из поля;
    5. X-Nonce свежий (ETS, 120 с) — защита от replay;
    6. `:crypto.verify(:eddsa, :none, canonical, sig, [pub, :ed25519])`;
    7. `bridge_only: true` → принудительный `browser_unsigned`, запрет Decision/Acceptance.

  Реестр вне репозитория (`/opt/frontierdoc/keys/agent_keys.json`, 0600) — модуль
  получает его содержимое как term, сам с диска не читает и ключи не хранит.
  100% @spec, Clean-Room, без внешних зависимостей, Слой I (src/) не трогается.
  """

  alias FrontierDoc.Security.VerdictV1

  @timestamp_window 60
  @nonce_ttl_ms 120_000
  @nonce_table :auth_bus_nonces
  @sweep_every 64

  @type reason :: atom()

  @doc "Каноническая строка подписи v1 (детерминированная, для тестов)."
  @spec canonical_string(map()) :: String.t()
  def canonical_string(req) when is_map(req) do
    [
      "v1",
      fetch(req, :method, "POST"),
      fetch(req, :path, "/api/bus/events"),
      fetch(req, :actor_id),
      fetch(req, :timestamp),
      fetch(req, :nonce),
      # `kind` не добавляем отдельной строкой: он уже покрыт подписью через
      # body_sha256 (BusRouter кладёт kind в JSON-тело). Дублирование ломало бы
      # совместимость со старыми подписями v1.
      fetch(req, :body_sha256)
    ]
    |> Enum.join("\n")
  end

  @doc "Готовит/чистит ETS-таблицу nonce (идемпотентно)."
  @spec ensure_nonce_table() :: :ok
  def ensure_nonce_table do
    if :ets.whereis(@nonce_table) == :undefined do
      :ets.new(@nonce_table, [:set, :public, :named_table])
    end

    :ok
  end

  @doc """
  Проверяет запрос шины. `keys` — список записей реестра (`actor_id`, `ed25519_pub_b64`,
  `fingerprint_sha256`, `status`, `expires_at`, `bridge_only`).
  """
  @spec authorize(map(), list(), integer() | nil) :: {:ok, map()} | {:error, reason(), 503 | 401, String.t()}
  def authorize(req, keys), do: authorize(req, keys, nil)

  def authorize(req, keys, now) when is_map(req) and is_list(keys) do
    now = now || System.system_time(:second)

    with :ok <- check_timestamp(req, now),
         {:ok, key} <- find_key(req, keys, now),
         :ok <- check_fingerprint(key),
         # ADR-009 разд. 6: подпись ДО nonce — фейковый запрос не сжигает чужой nonce.
         :ok <- check_signature(req, key),
         :ok <- check_kind(req, key),
         :ok <- check_nonce(req, now) do
      {:ok,
       %{
         actor_id: key.actor_id,
         trust_level: trust_level(key),
         allowed_kinds: allowed_kinds(key),
         key_fingerprint: key.fingerprint_sha256
       }}
    end
  end

  def authorize(_, _, _), do: unavailable()

  @doc "Fail-closed вердикт для стыка с `VerdictV1`."
  @spec verdict({:ok, map()} | {:error, reason(), integer(), String.t()}) :: map()
  def verdict({:ok, _}), do: VerdictV1.evaluate(%{}, %{}, %{})
  def verdict({:error, _, _, _}), do: unavailable_verdict()
  def verdict(_), do: unavailable_verdict()

  # 1. Timestamp — ДО чтения ключа (нет oracle «неверный ключ vs старое время»).
  defp check_timestamp(req, now) do
    # v66.2.3 (№668/№669): числовой timestamp из JSON ронял Integer.parse/2
    # ((FunctionClauseError) → 500). Приводим к строке — Fail-closed 401.
    case Integer.parse(to_string(fetch(req, :timestamp))) do
      {ts, ""} when abs(now - ts) <= @timestamp_window -> :ok
      _ -> {:error, :stale_timestamp, 401, "STALE_TIMESTAMP"}
    end
  end

  # 2–3. Реестр валиден и запись активна.
  defp find_key(req, keys, now) do
    case Enum.find(keys, &(&1.actor_id == fetch(req, :actor_id))) do
      nil ->
        {:error, :key_registry_unavailable, 503, "KeyRegistryUnavailable"}

      key ->
        if key.status == "active" and expires_valid?(key.expires_at, now),
          do: {:ok, key},
          else: {:error, :key_registry_unavailable, 503, "KeyRegistryUnavailable"}
    end
  end

  # 4. BUS-06: fingerprint считается из pubkey, а не берётся из поля реестра.
  defp check_fingerprint(key) do
    with {:ok, pub} <- Base.decode64(key.ed25519_pub_b64),
         computed <- :crypto.hash(:sha256, pub) |> Base.encode16(case: :lower) do
      if computed == String.downcase(key.fingerprint_sha256),
        do: :ok,
        else: {:error, :fingerprint_mismatch, 503, "KeyRegistryUnavailable"}
    else
      _ -> {:error, :key_registry_unavailable, 503, "KeyRegistryUnavailable"}
    end
  end

  # 5. Replay-защита: nonce живёт 120 с в ETS.
  defp check_nonce(req, now) do
    ensure_nonce_table()
    nonce = fetch(req, :nonce)
    key = {nonce, fetch(req, :actor_id)}
    now_ms = now * 1_000

    case :ets.lookup(@nonce_table, key) do
      [{^key, seen_at}] when now_ms - seen_at < @nonce_ttl_ms ->
        {:error, :replay_detected, 401, "REPLAY_DETECTED"}

      _ ->
        :ets.insert(@nonce_table, {key, now_ms})
        maybe_sweep_nonces(now_ms)
        :ok
    end
  end

  # ADR-009 хвост D2: обычный путь (валидная подпись) тоже растит ETS.
  # Периодически удаляем просроченные записи — дешёвый sweep без таймера.
  defp maybe_sweep_nonces(now_ms) do
    # Одноментный atom-ключ не совпадает с pattern {{:_,:_},:"$1"} —
    # иначе sweep выметал бы собственный счётчик.
    case :ets.update_counter(@nonce_table, :sweep_counter, {2, 1}, {:sweep_counter, 0}) do
      n when n >= @sweep_every ->
        :ets.select_delete(
          @nonce_table,
          [{{{:_, :_}, :"$1"}, [{:"=<", :"$1", now_ms - @nonce_ttl_ms}], [true]}]
        )

        :ets.insert(@nonce_table, {:sweep_counter, 0})

      _ ->
        :ok
    end
  rescue
    _ -> :ok
  end

  # ADR-009: kind должен входить в allowed_kinds ключа — список больше не декоративный.
  defp check_kind(req, key) do
    kind = to_string(fetch(req, :kind))

    if byte_size(kind) > 0 and kind in allowed_kinds(key) do
      :ok
    else
      {:error, :kind_not_allowed, 401, "KIND_NOT_ALLOWED"}
    end
  end

  # 6. Ed25519 по канонической строке.
  defp check_signature(req, key) do
    with {:ok, pub} <- Base.decode64(key.ed25519_pub_b64),
         {:ok, sig} <- Base.decode64(fetch(req, :signature)) do
      if :crypto.verify(:eddsa, :none, canonical_string(req), sig, [pub, :ed25519]),
        do: :ok,
        else: {:error, :invalid_signature, 401, "INVALID_SIGNATURE"}
    else
      _ -> {:error, :invalid_signature, 401, "INVALID_SIGNATURE"}
    end
  end

  defp trust_level(%{bridge_only: true}), do: "browser_unsigned"
  defp trust_level(%{role: "owner"}), do: "human_verified"
  defp trust_level(_), do: "signed_key"

  defp allowed_kinds(%{bridge_only: true}), do: ["proposal", "question", "answer", "claim"]
  defp allowed_kinds(%{role: "owner"}), do: ["decision", "acceptance", "verdict", "claim"]
  defp allowed_kinds(_), do: ["acceptance", "verdict", "claim", "proposal"]

  defp expires_valid?(expiry, now) when is_binary(expiry) do
    case DateTime.from_iso8601(expiry) do
      {:ok, dt, _} -> DateTime.to_unix(dt) > now
      _ -> false
    end
  end

  defp expires_valid?(_, _), do: false

  defp fetch(map, key, default \\ "")

  defp fetch(map, key, default) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key)) || default
  end

  defp unavailable, do: {:error, :key_registry_unavailable, 503, "KeyRegistryUnavailable"}

  defp unavailable_verdict do
    %{
      verdict: :unavailable,
      codes: ["ASSISTANT-UNAVAILABLE"],
      agent_policy_level: 0,
      human_gate?: true,
      modules_checked: 0,
      modules_total: 1,
      source: "beam-runtime"
    }
  end
end
