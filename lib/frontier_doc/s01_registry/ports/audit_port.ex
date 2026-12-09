defmodule FrontierDoc.S01Registry.Ports.AuditPort do
  @moduledoc """
  Hexagonal port for append-only audit events (ADR-009).

  Audit records are structs with a `type` field; the domain emits one event
  per state-changing command. No event is emitted for a refused command.
  """

  @type event :: struct()
  @callback append(event()) :: :ok
end
