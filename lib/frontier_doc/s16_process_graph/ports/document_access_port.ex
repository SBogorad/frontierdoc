defmodule FrontierDoc.S16ProcessGraph.Ports.DocumentAccessPort do
  @moduledoc """
  Resolves S-01 document access; absence of access fails closed.
  """

  @callback check(term()) :: term()
end
