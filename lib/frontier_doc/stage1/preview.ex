defmodule FrontierDoc.Stage1.Preview do
  @moduledoc """
  Single server-side generator and verifier for `preview_diff_token` and
  `preview_diff_sha256`. Both the direct preview endpoint and the NL admin
  plan endpoint call `generate/3`; no client-generated token is accepted.
  """

  alias FrontierDoc.Stage1.Groups

  @ttl_sec 300
  @schema "cms_group_command_api_v1"

  @doc "Generates a short-lived, single-use-per-command preview record."
  def generate(actor_id, commands, source) when is_list(commands) do
    canonical = Enum.map(commands, &Groups.canonical/1)
    expires_at = System.system_time(:second) + @ttl_sec

    payload = %{
      schema_version: @schema,
      actor_id: actor_id,
      commands: canonical,
      expires_at_utc: expires_at
    }

    sha256 = Jason.encode!(payload) |> sha256_hex()
    token = :crypto.strong_rand_bytes(32) |> Base.url_encode64(padding: false)

    %{
      token: token,
      sha256: sha256,
      commands: canonical,
      actor_id: actor_id,
      source: source,
      expires_at_utc: expires_at,
      consumed: []
    }
  end

  def generate(_actor_id, _commands, _source), do: %{commands: []}

  @doc "Public projection returned by both generator endpoints."
  def projection(record) do
    %{
      preview_diff_token: record.token,
      preview_diff_sha256: record.sha256,
      commands: record.commands,
      affected_entities: affected_entities(record.commands),
      expires_at_utc: record.expires_at_utc |> DateTime.from_unix!() |> DateTime.to_iso8601(),
      requires_human_confirmation: Enum.any?(record.commands, &Groups.critical?/1)
    }
  end

  @doc """
  Verifies and consumes one command from a preview. A token stays valid for
  the other commands of the same plan and dies once every command was used.
  """
  def consume(record, actor_id, submitted_sha256, command_payload) do
    canonical = Groups.canonical(command_payload)

    cond do
      is_nil(record) ->
        {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}

      record.expires_at_utc <= System.system_time(:second) ->
        {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}

      record.actor_id != actor_id ->
        {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}

      not is_binary(submitted_sha256) or submitted_sha256 != record.sha256 ->
        {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}

      not (canonical in record.commands) or canonical in record.consumed ->
        {:error, 412, "PREVIEW_CONFIRMATION_REQUIRED"}

      true ->
        {:ok, %{record | consumed: record.consumed ++ [canonical]}}
    end
  end

  defp affected_entities(commands) do
    commands
    |> Enum.flat_map(fn cmd ->
      case Map.get(cmd, "group_id") do
        nil -> []
        group_id -> [%{type: "group", id: group_id}]
      end
    end)
    |> Enum.uniq()
  end

  defp sha256_hex(binary), do: :crypto.hash(:sha256, binary) |> Base.encode16(case: :lower)
end
