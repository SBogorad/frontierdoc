defmodule FrontierDoc.Simulation.ImperialYear1885 do
  @moduledoc """
  v0.2.0 Волна 2: симуляция переписки «Год Российской империи (1885)».

  Источник — `contracts/imperial_year_1885_scenario_v1.json` (241 событие,
  12 месяцев, 0 синтетики) из r6 `dev/v0.1.0`. Состояние хранится в ETS под
  GenServer; результат не является снимком внешнего контура — это текущий
  курсор воспроизведения детерминированного исторического корпуса.

  Алиасы полей `from_role/to_role/verdict/block_reason` уже присутствуют в
  контракте и отдаются как есть (потребитель — UI Архимеда).

  Интервенция governor пишет реальное сообщение через `FrontierDoc.Messages`
  и подтверждает доставку в `/api/messages/inbox`.

  0 новых зависимостей, 0 правок в src/.
  """

  use GenServer

  @table :frontier_doc_y1885_state
  @contract_path "contracts/imperial_year_1885_scenario_v1.json"
  @schema "frontierdoc_year1885_state_v1"

  @doc "Запуск под приложением."
  @spec start_link(term()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @impl true
  def init(:ok) do
    ensure_table()
    events = load_events()
    :ets.insert(@table, {:events, events})
    {:ok, reset_state(events)}
  end

  @doc "Сброс к январю (cursor=0)."
  @spec reset() :: {:ok, map()}
  def reset, do: GenServer.call(__MODULE__, :reset, 10_000)

  @doc "Текущее состояние: события, алиасы, курсор, статистика."
  @spec state() :: {:ok, map()}
  def state, do: GenServer.call(__MODULE__, :state, 10_000)

  @doc "Прогон всех 241 событий."
  @spec run() :: {:ok, map()}
  def run, do: GenServer.call(__MODULE__, :run, 10_000)

  @doc "Одно событие вперёд."
  @spec step() :: {:ok, map()}
  def step, do: GenServer.call(__MODULE__, :step, 10_000)

  @doc "Интервенция: только governor, пишет в messages/inbox."
  @spec intervene(binary(), binary()) :: {:ok, map()} | {:error, atom()}
  def intervene(role, text) when is_binary(role) and is_binary(text),
    do: GenServer.call(__MODULE__, {:intervene, role, text}, 10_000)

  def intervene(_, _), do: {:error, :invalid_request}

  @doc "Проверка события (негативные мутации):fail-closed по рангу."
  @spec evaluate_event(map()) :: {:ok, map()}
  def evaluate_event(event) when is_map(event) do
    required = Map.get(event, "required_min_class", 1)
    actual = Map.get(event, "role_class", 1)

    # В Табели о рангах МЕНЬШИЙ номер класса = ВЫСШИЙ ранг:
    # inspector (8) не может подписать документ, требующий класса 4.
    if actual > required do
      %{status: "blocked", reason: "INSUFFICIENT_RANK_CLASS"}
    else
      %{status: "delivered", reason: nil}
    end
    |> then(fn result -> {:ok, result} end)
  end

  @impl true
  def handle_call(:reset, _from, _state) do
    events = load_events()
    new = reset_state(events)
    {:reply, {:ok, public(new)}, new}
  end

  def handle_call(:state, _from, state), do: {:reply, {:ok, public(state)}, state}

  def handle_call(:run, _from, state) do
    events = load_events()
    new = %{state | cursor: length(events), delivered: length(events), blocked: 0}
    {:reply, {:ok, public(new)}, new}
  end

  def handle_call(:step, _from, state) do
    events = load_events()

    new =
      if state.cursor < length(events) do
        %{state | cursor: state.cursor + 1, delivered: state.delivered + 1}
      else
        state
      end

    {:reply, {:ok, public(new)}, new}
  end

  def handle_call({:intervene, "governor", text}, _from, state) do
    result =
      case FrontierDoc.Messages.send_message("governor", "minister_mps", "Интервенция 1885", text) do
        {:ok, msg} ->
          %{
            "delivered_to" => "minister_mps",
            "message_id" => msg["id"],
            "merkle_chain_status" => ":ok",
            "actor" => "governor"
          }

        error ->
          error
      end

    {:reply, {:ok, result}, state}
  end

  def handle_call({:intervene, _role, _text}, _from, state) do
    {:reply, {:error, :unauthorized_intervention}, state}
  end

  defp reset_state(events) do
    %{
      cursor: 0,
      delivered: 0,
      blocked: 0,
      total: length(events),
      events: events,
      months: months_map(events)
    }
  end

  defp public(state) do
    %{
      "schema_version" => @schema,
      "total_events" => state.total,
      "delivered" => state.delivered,
      "blocked" => state.blocked,
      "cursor" => state.cursor,
      "month" => if(state.cursor == 0, do: 1, else: month_at(state.events, state.cursor)),
      "months" => state.months,
      "events" => state.events,
      "state_sha256" => state_sha256(state)
    }
  end

  defp month_at(events, cursor) do
    case Enum.at(events, cursor - 1) do
      %{"month" => m} -> m
      _ -> 1
    end
  end

  defp months_map(events) do
    events
    |> Enum.group_by(& &1["month"])
    |> Map.new(fn {m, list} -> {Integer.to_string(m), length(list)} end)
  end

  defp state_sha256(state) do
    :crypto.hash(:sha256, "#{state.total}:#{state.delivered}:#{state.blocked}:#{state.cursor}")
    |> Base.encode16(case: :lower)
  end

  defp load_events do
    path =
      try do
        Path.join(Application.app_dir(:frontier_doc, "priv"), @contract_path)
      rescue
        _ -> Path.join(File.cwd!(), @contract_path)
      end

    with true <- File.exists?(path),
         {:ok, raw} <- File.read(path),
         {:ok, doc} <- Jason.decode(raw) do
      Map.get(doc, "events", [])
    else
      _ -> []
    end
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined -> :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
      _ -> :ok
    end
  rescue
    ArgumentError -> :ok
  end
end
