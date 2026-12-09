defmodule FrontierDoc.S16ProcessGraph.Ports.DlpGatePort do
  @moduledoc """
  152-FZ gate: raw FIO/SNILS/passport is rejected; only tokenized PII passes.
  """

  @callback check(term()) :: term()
end
