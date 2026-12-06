defmodule FrontierDoc.Ai.DemoAssistProxy do
  @moduledoc """
  Серверный прокси демо-помощника `POST /api/ai/demo-assist` (v66.1.1, №567 §2).

  Зачем сервер: демо-ключ провайдера не должен попадать в браузер, APK или
  репозиторий. Ключ живёт только в окружении (`FRONTIER_DEMO_AI_KEY`), в лог
  не пишется ни он, ни промпт, ни ответ провайдера.

  BYOK: пользовательский ключ здесь не принимается и не хранится — по канону
  (№489/№496) он остаётся в `sessionStorage` клиента и идёт в провайдера напрямую.
  Если запрос пытается передать ключ в теле — это ошибка клиента, а не режим.

  Fail-closed:
    * нет ключа в окружении      -> 503 `DEMO_KEY_UNAVAILABLE`
    * нет апстрима в окружении   -> 503 `DEMO_UPSTREAM_UNAVAILABLE`
    * квота исчерпана            -> 429 `DEMO_QUOTA_EXCEEDED`
    * ключ в теле (BYOK)         -> 400 `BYOK_NOT_ACCEPTED_SERVER_SIDE`

  Счётчики — ETS, по IP: 10/мин, 60/час, $0.50/сутки (политика —
  `FrontierDoc.Security.DemoAssistQuota`, чистые функции).
  """

  require Logger

  alias FrontierDoc.Security.DemoAssistQuota

  @table :frontier_doc_demo_assist
  @minute_ms 60_000
  @hour_ms 3_600_000
  @day_ms 86_400_000

  @type result ::
          {:ok, %{text: String.t(), quota: map()}} | {:error, 400 | 429 | 503, String.t()}

  @doc "Инициализация таблицы счётчиков (идемпотентно)."
  @spec ensure_table() :: :ok
  def ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        :ets.new(@table, [:named_table, :public, :set, read_concurrency: true, write_concurrency: true])
        :ok

      _ ->
        :ok
    end
  rescue
    ArgumentError -> :ok
  end

  @doc """
  Оценка стоимости запроса НА СЕРВЕРЕ (№578/№567).

  Клиентский `estimated_cost_usd` не является доверенным: он приходит из браузера
  и может быть нулём или отрицательным, чтобы обойти $0.50. Считаем сами по длине
  запроса и берем максимум из двух — клиент может только завысить, не занизить.
  """
  @spec server_cost_estimate(String.t()) :: float()
  def server_cost_estimate(prompt) when is_binary(prompt) do
    # Базовая цена запроса + поминутная ставка по длине (≈ $0.00002 на символ,
    # минимум $0.002 — дешевле одного вызова не бывает).
    0.002 + byte_size(prompt) * 0.00002
  end

  @doc """
  Обработать запрос демо-помощника.

  `request` — карта с `:ip` и `:prompt` (и, возможно, `:estimated_cost_usd`).
  Возвращает текст ответа и снимок квоты либо `{:error, status, code}`.
  """
  @spec assist(map()) :: result()
  def assist(request) when is_map(request) do
    with :ok <- reject_byok(request),
         {:ok, key} <- demo_key(),
         {:ok, upstream} <- upstream_url(),
         ip when is_binary(ip) and ip != "" <- Map.get(request, :ip),
         {:ok, quota} <- consume_quota(ip, cost_for(request)),
         {:ok, text} <- call_upstream(upstream, key, request) do
      {:ok, %{text: text, quota: quota}}
    else
      {:error, status, code} -> {:error, status, code}
      _ -> {:error, 400, "BAD_REQUEST"}
    end
  end

  @doc "Стоимость для списания: максимум из серверной оценки и клиентской."
  @spec cost_for(map()) :: float()
  def cost_for(request) when is_map(request) do
    server = server_cost_estimate(Map.get(request, :prompt, "") || "")
    client = Map.get(request, :estimated_cost_usd, 0)
    client = if is_number(client) and client >= 0, do: client * 1.0, else: 0.0
    max(server, client)
  end

  # Ключ в теле = попытка BYOK через сервер. Канон запрещает: ключ попал бы
  # в лог запроса. Отказываем до чтения окружения.
  defp reject_byok(request) do
    forbidden = [:api_key, :authorization, :provider_key, :byok_key, "api_key", "authorization"]

    if Enum.any?(forbidden, &Map.has_key?(request, &1)) do
      {:error, 400, "BYOK_NOT_ACCEPTED_SERVER_SIDE"}
    else
      :ok
    end
  end

  defp demo_key do
    case System.get_env("FRONTIER_DEMO_AI_KEY") do
      key when is_binary(key) and byte_size(key) > 0 -> {:ok, key}
      _ -> {:error, 503, "DEMO_KEY_UNAVAILABLE"}
    end
  end

  defp upstream_url do
    case System.get_env("FRONTIER_DEMO_AI_URL") do
      url when is_binary(url) and byte_size(url) > 0 -> {:ok, url}
      _ -> {:error, 503, "DEMO_UPSTREAM_UNAVAILABLE"}
    end
  end

  @doc """
  Проверить и израсходовать квоту для IP. Отдельно от сетевого вызова, чтобы
  политику можно было проверить тестом без апстрима.
  """
  @spec consume_quota(String.t(), number()) :: {:ok, map()} | {:error, 429, String.t()}
  def consume_quota(ip, cost) when is_binary(ip) do
    ensure_table()
    now = System.monotonic_time(:millisecond)
    state = current_state(ip, now)

    case DemoAssistQuota.authorize(%{ip: ip}, state, %{req_cost_usd: cost}) do
      {:ok, next} ->
        :ets.insert(@table, {ip, now, next.minute_count, next.hour_count, next.day_cost_usd})
        {:ok, %{minute: next.minute_count, hour: next.hour_count, day_usd: next.day_cost_usd}}

      {:error, _reason, 429, code} ->
        {:error, 429, code}
    end
  end

  defp current_state(ip, now) do
    case :ets.lookup(@table, ip) do
      [{^ip, ts, minute, hour, day_cost}] ->
        %{
          minute_count: if(now - ts < @minute_ms, do: minute, else: 0),
          hour_count: if(now - ts < @hour_ms, do: hour, else: 0),
          day_cost_usd: if(now - ts < @day_ms, do: day_cost, else: 0.0)
        }

      _ ->
        %{minute_count: 0, hour_count: 0, day_cost_usd: 0.0}
    end
  end

  # Апстрим опционален: без него отвечаем 503, а не «пустым успехом».
  # Ключ и промпт не логируются; в лог идёт только решение.
  defp call_upstream(url, key, request) do
    body =
      Jason.encode!(%{
        model: System.get_env("FRONTIER_DEMO_AI_MODEL", "demo"),
        messages: [%{role: "user", content: Map.get(request, :prompt, "")}]
      })

    headers = [
      {~c"authorization", String.to_charlist("Bearer " <> key)},
      {~c"content-type", ~c"application/json"}
    ]

    request_tuple = {String.to_charlist(url), headers, ~c"application/json", body}

    case safe_post(request_tuple) do
      {:ok, {{_, 200, _}, _headers, resp_body}} ->
        {:ok, extract_text(to_string(resp_body))}

      {:ok, {{_, status, _}, _headers, _body}} ->
        Logger.warning("demo_assist upstream_status=#{status}")
        {:error, 503, "DEMO_UPSTREAM_UNAVAILABLE"}

      {:error, reason} ->
        Logger.warning("demo_assist upstream_error=#{inspect(reason)}")
        {:error, 503, "DEMO_UPSTREAM_UNAVAILABLE"}
    end
  end

  # :httpc — часть OTP, новых зависимостей не добавляем.
  defp safe_post(request_tuple) do
    :inets.start()
    :ssl.start()

    case :httpc.request(:post, request_tuple, [timeout: 8_000, connect_timeout: 4_000], body_format: :binary) do
      {:ok, response} -> {:ok, response}
      {:error, reason} -> {:error, reason}
    end
  rescue
    e -> {:error, e}
  end

  # Ответ провайдера не обязан быть JSON-совместимым; не падаем на разборе.
  defp extract_text(raw) do
    case Jason.decode(raw) do
      {:ok, %{"choices" => [%{"message" => %{"content" => text}} | _]}} when is_binary(text) -> text
      {:ok, %{"text" => text}} when is_binary(text) -> text
      _ -> raw
    end
  rescue
    _ -> raw
  end
end
