defmodule FrontierDoc.Storage.Adapter.PostgresAdapter do
  @moduledoc """
  Контур Tier 3: PostgreSQL 16+ (двухтемпоральные узлы, PII-vault по 152-ФЗ).

  Активируется `FRONTIER_STORAGE=postgres`. Пока драйвер `postgrex` не
  подключён в зависимости, адаптер работает в режиме Fail-Closed: любые
  операции возвращают ошибку, а не тихо теряют данные.
  """
  @behaviour FrontierDoc.Storage.Adapter

  @impl true
  def put(_doc_id, _record), do: {:error, :postgres_driver_missing}

  @impl true
  def get(_doc_id), do: {:error, :postgres_driver_missing}

  @impl true
  def list_all, do: []

  @impl true
  def health, do: {:error, :postgres_driver_missing}

  @doc "Доступность драйвера (для диагностики и метрик)."
  def driver_available? do
    case Code.ensure_loaded(Postgrex) do
      {:module, Postgrex} -> true
      _ -> false
    end
  end
end
