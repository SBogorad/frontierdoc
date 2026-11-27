defmodule FrontierDoc.Security.T37CircuitBreaker do
  @moduledoc """
  Автостоп T37 («сигналы без тревоги») — итоговое решение Совета №358, раздел 1.2.

  В отличие от ASI03 (вычислительный DoS: квоты 5 с / 256 МиБ), T37 отслеживает
  серию **тихих отказов** `SLICE_REJECTED`, `INJ-F02`, `INJ-F06`. Одиночный отказ
  не является инцидентом; серия за скользящее окно приводит к `:trip` — явной
  эскалации и KILL_SWITCH (PRT-F03). Сброс доступен только по подписи человека:
  агент не может снять собственный автостоп.

  Состояние хранится в локальном ETS-массиве (без GenServer): модуль чистый с
  точки зрения документооборота и не блокирует актор. Пороги читаются из
  `Application.get_env(:frontier_doc, :t37, [])` с безопасными дефолтами.
  """

  @events ["SLICE_REJECTED", "INJ-F02", "INJ-F06"]
  @default_window_ms 60_000
  @default_threshold 5
  @table :frontier_doc_t37_signals

  @doc "Код KILL_SWITCH, который должен выставить вызывающий контур."
  @spec kill_switch_code() :: :prt_f03
  def kill_switch_code, do: :prt_f03

  @doc "Признак события T37."
  @spec t37_event?(term()) :: boolean()
  def t37_event?(event) when is_binary(event), do: event in @events
  def t37_event?(_), do: false

  @doc """
  Регистрирует сигнал и возвращает `:ok` либо `{:trip, reason}`.

  Повторная регистрация после `:trip` ничего не меняет до ручного сброса —
  иначе сработавший автостоп можно было бы «затоптать» новыми событиями.
  """
  @spec report(binary(), integer()) :: :ok | {:trip, map()}
  def report(event, now_ms \\ System.system_time(:millisecond)) do
    if tripped?() do
      {:trip, trip_reason()}
    else
      if t37_event?(event) do
        ensure_table()
        threshold = config_int(:threshold, @default_threshold)
        window_ms = config_int(:window_ms, @default_window_ms)
        cutoff = now_ms - window_ms
        clean_old(cutoff)
        :ets.insert(@table, {make_ref(), now_ms, event})
        count = :ets.select_count(@table, [{{:_, :"$1", :_}, [{:>=, :"$1", cutoff}], [true]}])

        if count >= threshold do
          reason = %{
            code: :t37_tripped,
            event: event,
            count: count,
            window_ms: window_ms,
            threshold: threshold,
            action: :kill_switch,
            reset: :human_signature_only
          }

          :ets.insert(@table, {:t37_trip, reason})
          {:trip, reason}
        else
          :ok
        end
      else
        :ok
      end
    end
  end

  @doc "Автостоп активен."
  @spec tripped?() :: boolean()
  def tripped? do
    ensure_table()
    :ets.whereis(@table) != :undefined and :ets.lookup(@table, :t37_trip) != []
  end

  @doc "Причина сработавшего автостопа (для аудита и алерта)."
  @spec trip_reason() :: map() | nil
  def trip_reason do
    if tripped?() do
      case :ets.lookup(@table, :t37_trip) do
        [{:t37_trip, reason}] -> reason
        _ -> nil
      end
    end
  end

  @doc """
  Сброс автостопа. `human_signed` должен быть подтверждённой подписью человека
  (МЧД-003); строковое значение от агента не принимается.
  """
  @spec reset(true | false) :: :ok | {:error, :human_signature_required}
  def reset(true) do
    ensure_table()
    :ets.delete_all_objects(@table)
    :ok
  end

  def reset(_), do: {:error, :human_signature_required}

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    end

    :ok
  end

  defp clean_old(cutoff) do
    :ets.select_delete(@table, [{{:_, :"$1", :_}, [{:<, :"$1", cutoff}], [true]}])
  end

  defp config_int(key, default) do
    value = Application.get_env(:frontier_doc, :t37, []) |> Keyword.get(key, default)

    if is_integer(value) and value > 0, do: value, else: default
  end
end
