defmodule FrontierDoc.S01Registry.Ports.StoragePort do
  @moduledoc """
  Hexagonal port for document persistence (ADR-009).

  The domain functions in this slice are pure and keep the document map as
  their state; this port documents the adapter boundary for a future
  persistent implementation. `c/2` is the read side, `write/2` the write side.
  """

  @type doc :: map()
  @callback fetch(doc_id :: binary()) :: {:ok, doc()} | {:error, :not_found}
  @callback write(doc()) :: {:ok, doc()}
end
