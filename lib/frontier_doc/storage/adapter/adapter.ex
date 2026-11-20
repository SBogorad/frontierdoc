defmodule FrontierDoc.Storage.Adapter do
  @moduledoc """
  Поведение хранилища документов (Том 41/43/44: Tier 3).

  Два взаимозаменяемых контура:

    * `FrontierDoc.Storage.Adapter.ETSAdapter` — по умолчанию. Автономный
      офлайн-контур без внешней СБД: работает в CI и на демо-стенде.
    * `FrontierDoc.Storage.Adapter.PostgresAdapter` — промышленный контур,
      включается переменной окружения `FRONTIER_STORAGE=postgres`.

  Выбор адаптера не влияет на ядро Gleam: правила проверяются одинаково,
  меняется только способ хранения.
  """

  @callback put(doc_id :: String.t(), record :: map()) :: :ok | {:error, term()}
  @callback get(doc_id :: String.t()) :: {:ok, map()} | {:error, :not_found}
  @callback list_all() :: [map()]
  @callback health() :: :ok | {:error, term()}

  @doc "Активный адаптер по переменной FRONTIER_STORAGE (по умолчанию ets)."
  def impl do
    case System.get_env("FRONTIER_STORAGE", "ets") do
      "postgres" -> FrontierDoc.Storage.Adapter.PostgresAdapter
      _ -> FrontierDoc.Storage.Adapter.ETSAdapter
    end
  end

  @doc """
  Сохраняет документ в выбранный контур.

  Для `ETSAdapter` это no-op: состояние уже в ETS и в .etf-снапшоте.
  Для `PostgresAdapter` — транзакционная запись ревизии.
  """
  def persist(doc_id, record) do
    case impl() do
      FrontierDoc.Storage.Adapter.ETSAdapter -> :ok
      mod -> mod.put(doc_id, record)
    end
  end

  @doc "Делегирует вызов активному адаптеру."
  def put(doc_id, record), do: impl().put(doc_id, record)
  def get(doc_id), do: impl().get(doc_id)
  def list_all, do: impl().list_all()
  def health, do: impl().health()
end
