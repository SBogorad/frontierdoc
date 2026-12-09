defmodule FrontierDoc.S01Registry.Ports.SignatureVerifierPort do
  @moduledoc """
  Hexagonal port for human MCHD-003 signature verification (ADR-009).

  Only a human with a valid machine-readable mandate may sign; an AI agent is
  never a legal subject (63-FZ / 152-FZ legal frame).
  """

  @callback verified_human_mchd_003?(doc :: map()) :: boolean()
end
