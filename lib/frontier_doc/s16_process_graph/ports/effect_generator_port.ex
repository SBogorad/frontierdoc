defmodule FrontierDoc.S16ProcessGraph.Ports.EffectGeneratorPort do
  @moduledoc """
  Generates free-text effects per downstream process; no fixed scale.
  """

  @callback check(term()) :: term()
end
