defmodule FrontierDoc.S16.Graph do
  @moduledoc """
  Текущее состояние графа процессов S-16 (ТЗ №39 §6, Постановление №776).

  Хранится ТОЛЬКО текущее состояние: ни версий, ни истории, ни битемпоральности
  (ТЗ №39 §6.3, §14; №776). Идентичность процесса — внешний `code`; у каждой
  вершины и связи есть признак происхождения `:import | :manual`.

  **Не путать с `FrontierDoc.ProcessGraph`** — это другой контракт
  (`process_graph_v1`, Letter 32): наблюдения в 8 колонок, ревизии,
  битемпоральность. S-16 историю не ведёт, поэтому у него отдельное ядро.

  Реализация: одна строка ETS (таблица `:frontier_doc_s16_graph`, ключ `:state`)
  — чтения без блокировок, запись целиком атомарна (один `:ets.insert`).
  Записи сериализованы машинным замком `:global.trans`; импорт и ручная правка
  идут через него. Масштаб (1000 процессов / 1000 документов в день, №767 T-09)
  не требует СУБД: состояние целиком в памяти процесса. Таблицы PostgreSQL
  (`process_nodes` / `process_edges` по T-02) — отдельный срез; API импорта
  сформулирован так, чтобы durable-хранилище встало за ним без изменения
  контракта.

  Снимок детерминирован: процессы по `code`, связи по
  `{from_code, to_code, condition, data, performers, systems, norm}`.
  `sha256` — хеш канонического терма (`:erlang.term_to_binary/2` с
  `[:deterministic]`, ключи карт сортируются) — это `graph_state_sha256` для
  следа запросов без хранения снимков (№776 B-07/B-14).
  """

  alias FrontierDoc.S16.Import

  @table :frontier_doc_s16_graph
  @key :state
  @lock {__MODULE__, :write}

  @type origin :: :import | :manual

  @empty %{processes: %{}, links: []}

  # ─── Чтение ────────────────────────────────────────────────────────────────

  @doc """
  Детерминированный снимок текущего состояния:
  `%{processes: [...], links: [...], sha256: binary}`.
  """
  @spec snapshot() :: %{processes: [map()], links: [map()], sha256: binary()}
  def snapshot do
    state = read()
    processes = state.processes |> Map.values() |> Enum.sort_by(& &1.code)
    links = Enum.sort_by(state.links, &link_sort_key/1)
    %{processes: processes, links: links, sha256: sha256_of(processes, links)}
  end

  @doc "Хеш канонического состояния графа (`graph_state_sha256`)."
  @spec state_sha256() :: binary()
  def state_sha256, do: snapshot().sha256

  @doc "Процесс по коду или `nil`."
  @spec process(binary()) :: map() | nil
  def process(code) when is_binary(code), do: Map.get(read().processes, code)
  def process(_), do: nil

  @doc "Связи, исходящие из процесса (в каноническом порядке)."
  @spec links_from(binary()) :: [map()]
  def links_from(code) when is_binary(code) do
    read().links |> Enum.filter(&(&1.from_code == code)) |> Enum.sort_by(&link_sort_key/1)
  end

  def links_from(_), do: []

  # ─── Импорт ────────────────────────────────────────────────────────────────

  @doc """
  Полный импорт: новое состояние заменяет текущее целиком.

  `payload` — канонический `process_graph_import_v1` (см. `FrontierDoc.S16.Import`).
  `opts`: `:dry_run` (по умолчанию `false`) — посчитать отчёт, не меняя состояние.

  Возвращает `{:ok, отчёт}` либо `{:error, код, подробность}` — при любой ошибке
  состояние не изменяется (атомарность).

  Отчёт: `added`, `updated`, `unchanged`, `removed_codes` (отсортированы),
  `overwritten_manual_edits` (число затёртых ручных правок),
  `overwritten_manual_codes`, `links_imported`, `dry_run`,
  `graph_state_sha256` (состояние после импорта; для `dry_run` — которое было бы).
  """
  @spec import(map(), keyword()) :: {:ok, map()} | {:error, atom(), binary()}
  def import(payload, opts \\ []) do
    dry_run? = Keyword.get(opts, :dry_run, false)

    case Import.validate(payload) do
      {:ok, %{processes: processes, links: links}} ->
        lock(fn -> apply_import(processes, links, dry_run?) end)

      {:error, code, detail} ->
        {:error, code, detail}
    end
  end

  defp apply_import(processes, links, dry_run?) do
    current = read()
    new_processes = Map.new(processes, fn p -> {p.code, Map.put(p, :origin, :import)} end)
    new_links = Enum.map(links, &Map.put(&1, :origin, :import))
    new_state = %{processes: new_processes, links: new_links}

    report = build_report(current, new_state, dry_run?)
    unless dry_run?, do: write(new_state)
    {:ok, report}
  end

  defp build_report(current, new_state, dry_run?) do
    cur_codes = current.processes |> Map.keys() |> Enum.sort()
    new_codes = new_state.processes |> Map.keys() |> Enum.sort()

    added = new_codes -- cur_codes
    removed = cur_codes -- new_codes
    common = new_codes -- added

    {updated, unchanged} =
      Enum.split_with(common, fn code ->
        content(current.processes[code]) != content(new_state.processes[code])
      end)

    manual_codes =
      cur_codes
      |> Enum.filter(&(Map.get(current.processes[&1], :origin) == :manual))
      |> Enum.filter(&(&1 in new_codes))

    manual_links = Enum.count(current.links, &(Map.get(&1, :origin) == :manual))
    processes = new_state.processes |> Map.values() |> Enum.sort_by(& &1.code)
    links = Enum.sort_by(new_state.links, &link_sort_key/1)

    %{
      dry_run: dry_run?,
      added: added,
      updated: updated,
      unchanged: unchanged,
      removed_codes: removed,
      overwritten_manual_edits: length(manual_codes) + manual_links,
      overwritten_manual_codes: manual_codes,
      links_imported: length(new_state.links),
      graph_state_sha256: sha256_of(processes, links)
    }
  end

  # Содержимое без признака происхождения — для сравнения «изменилось/нет».
  defp content(process), do: Map.delete(process, :origin)

  # ─── Ручные правки ────────────────────────────────────────────────────────

  @doc """
  Ручная правка процесса (происхождение `:manual`). Возвращает
  `{:ok, :created | :updated}` либо `{:error, код, подробность}`.
  Действует до следующего импорта (ТЗ №39 §7).
  """
  @spec put_process(map()) :: {:ok, :created | :updated} | {:error, atom(), binary()}
  def put_process(attrs) when is_map(attrs) do
    payload = %{schema_version: Import.schema_version(), processes: [attrs], links: []}

    case Import.validate(payload) do
      {:ok, %{processes: [process]}} ->
        lock(fn ->
          state = read()
          existed? = Map.has_key?(state.processes, process.code)
          new = %{state | processes: Map.put(state.processes, process.code, Map.put(process, :origin, :manual))}
          write(new)
          {:ok, if(existed?, do: :updated, else: :created)}
        end)

      {:error, code, detail} ->
        {:error, code, detail}
    end
  end

  def put_process(_), do: {:error, :import_schema_invalid, "процесс не объект"}

  @doc """
  Ручное добавление связи (происхождение `:manual`). Концы обязаны
  существовать; идентичная связь отклоняется.
  """
  @spec add_link(map()) :: {:ok, :created} | {:error, atom(), binary()}
  def add_link(attrs) when is_map(attrs) do
    lock(fn ->
      state = read()
      processes = state.processes |> Map.values() |> Enum.map(&content/1)

      payload = %{
        schema_version: Import.schema_version(),
        processes: processes,
        links: [attrs]
      }

      case Import.validate(payload) do
        {:ok, %{links: [link]}} ->
          key = Import.link_key(link)

          case Enum.any?(state.links, &(Import.link_key(content(&1)) == key)) do
            true -> {:error, :duplicate_link, "#{link.from_code} -> #{link.to_code}"}
            false ->
              write(%{state | links: [Map.put(link, :origin, :manual) | state.links]})
              {:ok, :created}
          end

        {:error, code, detail} ->
          {:error, code, detail}
      end
    end)
  end

  def add_link(_), do: {:error, :import_schema_invalid, "связь не объект"}

  # ─── Служебное ─────────────────────────────────────────────────────────────

  @doc "Очистить состояние (тесты, стенд)."
  @spec reset() :: :ok
  def reset do
    lock(fn ->
      ensure_table()
      :ets.insert(@table, {@key, @empty})
      :ok
    end)
  end

  defp read do
    ensure_table()

    case :ets.lookup(@table, @key) do
      [{@key, state}] -> state
      [] -> @empty
    end
  end

  defp write(state) do
    ensure_table()
    :ets.insert(@table, {@key, state})
    :ok
  end

  defp ensure_table do
    case :ets.whereis(@table) do
      :undefined ->
        try do
          :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
        rescue
          ArgumentError -> :ok
        end

      _ref ->
        :ok
    end

    :ok
  end

  defp lock(fun) do
    :global.trans(@lock, fun)
  end

  defp link_sort_key(link) do
    {link.from_code, link.to_code, link.condition, link.data, link.performers, link.systems,
     link.norm}
  end

  defp sha256_of(processes, links) do
    :crypto.hash(:sha256, :erlang.term_to_binary({processes, links}, [:deterministic]))
    |> Base.encode16(case: :lower)
  end
end
