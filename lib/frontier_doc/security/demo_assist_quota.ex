defmodule FrontierDoc.Security.DemoAssistQuota do
  @moduledoc """
  v66.1.1 (заготовка по заданию «Эгиды» №516): серверный прокси `POST /api/ai/demo-assist`.

  Чистая fail-closed политика квот — без реального HTTP, без external зависимостей,
  без ключей и промптов в логах/WAL/EvidenceBundle. Роутинг и VPS-прокси остаются
  за Zed/Orca; здесь только детерминированный расчёт решения.

  Лимиты: 10 req/min на IP, 60 req/hour на IP, $0.50/сутки общий потолок.
  При исчерпании — `{:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}`.

  Ключ провайдера НИКОГДА не принимается и не хранится этим модулем (BYOK —
  только в sessionStorage клиента, демо-ключ — только в .env на VPS).
  100% @spec, Clean-Room, Слой I (src/) не трогается.
  """

  @per_minute 10
  @per_hour 60
  @daily_usd 0.50

  @type decision :: {:ok, map()} | {:error, atom(), 429, String.t()}

  @doc "Лимиты машиночитаемо (для тестов и VPS-прокси)."
  @spec limits() :: %{per_minute: pos_integer(), per_hour: pos_integer(), daily_usd: float()}
  def limits, do: %{per_minute: @per_minute, per_hour: @per_hour, daily_usd: @daily_usd}

  @doc """
  Решение по запросу демо-помощника. `state` — карта счётчиков:
  `minute_count`, `hour_count`, `day_cost_usd`. `req_cost_usd` — оценка стоимости.
  """
  @spec authorize(map(), map(), map()) :: decision()
  def authorize(request, state, opts \\ %{})

  def authorize(request, state, opts) when is_map(request) and is_map(state) and is_map(opts) do
    minute = Map.get(state, :minute_count, 0)
    hour = Map.get(state, :hour_count, 0)
    day_cost = Map.get(state, :day_cost_usd, 0.0)
    cost = Map.get(opts, :req_cost_usd, Map.get(request, :estimated_cost_usd, 0.0))
    ip = Map.get(request, :ip)

    cond do
      not is_binary(ip) or byte_size(ip) == 0 ->
        {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}

      minute >= @per_minute or hour >= @per_hour ->
        {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}

      not is_number(cost) or cost < 0 ->
        {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}

      day_cost + cost > @daily_usd ->
        {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}

      true ->
        {:ok,
         %{
           allowed: true,
           minute_count: minute + 1,
           hour_count: hour + 1,
           day_cost_usd: day_cost + cost,
           note: "DEMO_ASSIST_SERVER_PROXY_ONLY"
         }}
    end
  end

  def authorize(_, _, _), do: {:error, :demo_quota_exceeded, 429, "DEMO_QUOTA_EXCEEDED"}

  @doc "Проверка, что в ответе и метаданных нет секретов — всегда true, модуль их не принимает."
  @spec secrets_free?(term()) :: boolean()
  def secrets_free?(term) when is_binary(term) do
    not Regex.match?(~r/(sk-[A-Za-z0-9]{16,}|api[_-]?key\s*[:=])/i, term)
  end

  def secrets_free?(map) when is_map(map), do: Enum.all?(map, fn {_k, v} -> secrets_free?(v) end)
  def secrets_free?(list) when is_list(list), do: Enum.all?(list, &secrets_free?/1)
  def secrets_free?(_), do: true
end
