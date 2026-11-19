defmodule FrontierDoc.Storage.Adapter.ETSAdapter do
  @moduledoc "Контур Tier 1/2: :ets + снимки состояния. Значение по умолчанию."
  @behaviour FrontierDoc.Storage.Adapter

  @table :frontier_doc_registry

  @impl true
  def put(doc_id, record) do
    ensure_table()
    :ets.insert(@table, {doc_id, record})
    :ok
  rescue
    _ -> {:error, :ets_unavailable}
  end

  @impl true
  def get(doc_id) do
    ensure_table()

    case :ets.lookup(@table, doc_id) do
      [{^doc_id, record}] -> {:ok, record}
      [] -> {:error, :not_found}
    end
  rescue
    _ -> {:error, :not_found}
  end

  @impl true
  def list_all do
    ensure_table()
    :ets.tab2list(@table) |> Enum.map(fn {_id, record} -> record end)
  rescue
    _ -> []
  end

  @impl true
  def health do
    ensure_table()
    :ok
  rescue
    _ -> {:error, :ets_unavailable}
  end

  defp ensure_table do
    if :ets.whereis(@table) == :undefined do
      :ets.new(@table, [:named_table, :public, :set, read_concurrency: true])
    end
  end
end
