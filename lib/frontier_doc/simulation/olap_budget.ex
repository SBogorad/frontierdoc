defmodule FrontierDoc.Simulation.OlapBudget do
  @moduledoc """
  Измеримые пороги ASI03 / OLAP-07 — итоговое решение Совета №358, раздел 1.2.

  Срез до 100 000 событий должен уложиться в 5 с и 256 МиБ; число прогонов
  Монте-Карло ограничено квотой 1000..10000. Превышение любого порога —
  Fail-Closed **до** запуска расчёта, а не после.

  Пороги читаются из `Application.get_env(:frontier_doc, :olap07, [])`, чтобы
  Zed мог перенастроить их без правки кода. Дефолты зафиксированы в модуле.
  """

  @deadline_ms 5_000
  @max_memory_bytes 268_435_456
  @max_slice_events 100_000
  @min_trials 1_000
  @max_trials 10_000

  @doc "Таймаут верификации цепи и расчётов в миллисекундах."
  @spec deadline_ms() :: pos_integer()
  def deadline_ms, do: config_int(:deadline_ms, @deadline_ms)

  @doc "Лимит памяти на срез в байтах (256 МиБ)."
  @spec max_memory_bytes() :: pos_integer()
  def max_memory_bytes, do: config_int(:max_memory_bytes, @max_memory_bytes)

  @doc "Проверка квоты числа прогонов Монте-Карло."
  @spec trials_allowed?(term()) :: boolean()
  def trials_allowed?(n) when is_integer(n) and n >= @min_trials and n <= @max_trials, do: true
  def trials_allowed?(_), do: false

  @doc """
  Комплексная проверка бюджета перед запуском расчёта.

  `memory_bytes` — дельта `:erlang.memory(:total)`, снятая вызывающим контуром
  до и после подготовки среза. При неизвестном размере (`nil`) считаем
  Fail-Closed: неизвестность не равна нулю.
  """
  @spec check(map()) :: :ok | {:fail_closed, atom()}
  def check(params) when is_map(params) do
    events = Map.get(params, :slice_events, Map.get(params, "slice_events"))
    trials = Map.get(params, :n_trials, Map.get(params, "n_trials"))
    elapsed = Map.get(params, :elapsed_ms, Map.get(params, "elapsed_ms"))
    memory = Map.get(params, :memory_bytes, Map.get(params, "memory_bytes"))

    cond do
      not is_integer(events) or events < 0 or events > @max_slice_events ->
        {:fail_closed, :slice_events_quota}

      not trials_allowed?(trials) ->
        {:fail_closed, :n_trials_quota}

      not is_integer(elapsed) or elapsed < 0 or elapsed > deadline_ms() ->
        {:fail_closed, :deadline_exceeded}

      not is_integer(memory) or memory < 0 or memory > max_memory_bytes() ->
        {:fail_closed, :memory_quota}

      true ->
        :ok
    end
  end

  def check(_), do: {:fail_closed, :invalid_params}

  @doc "Результат таймаута Task приводится к единому Fail-Closed коду."
  @spec timeout_result() :: {:fail_closed, atom()}
  def timeout_result, do: {:fail_closed, :deadline_exceeded}

  defp config_int(key, default) do
    value = Application.get_env(:frontier_doc, :olap07, []) |> Keyword.get(key, default)

    if is_integer(value) and value > 0, do: value, else: default
  end
end
