defmodule FrontierDoc.S16ProcessGraph.Ports.GraphStorePort do
  @moduledoc """
  Stores imported process nodes and their edges (ADR-009 port).
  """

  @callback check(term()) :: term()
end
