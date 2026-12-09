defmodule FrontierDoc.S01Registry.Ports.MandatePort do
  @moduledoc """
  Hexagonal port for MCHD-003 mandate / authority checks (ADR-009).

  Authority metadata is never taken from a client payload: an adapter must
  resolve it from a server-side trusted record keyed by an authenticated actor.
  """

  @callback has_mandate?(actor_role :: binary(), opts :: keyword()) :: boolean()
end
