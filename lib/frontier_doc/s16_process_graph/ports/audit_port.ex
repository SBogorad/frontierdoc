defmodule FrontierDoc.S16ProcessGraph.Ports.AuditPort do
  @moduledoc """
  Append-only process-analysis audit entries (ADR-009 port).
  """

  @callback check(term()) :: term()
end
