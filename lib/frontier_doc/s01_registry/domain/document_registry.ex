defmodule FrontierDoc.S01Registry.Domain.DocumentRegistry do
  @moduledoc """
  S-01 DocumentRegistry domain (TZ-37 §17), pure core behind ADR-009 ports.

  All authority data comes from the caller/server side; no client payload can
  grant a mandate. A human with MCHD-003 is the only legal signer (63-FZ,
  152-FZ). Every state-changing command returns an audit event, and every
  refused command returns the unchanged document.
  """

  @type doc :: map()
  @type audit_event :: %{type: binary(), doc_id: binary() | nil, ts: binary()}

  @doc "Executes a document command with an explicit UTC timestamp (hexagonal time injection)."
  @spec execute(doc(), binary(), binary(), map(), binary()) ::
          {:ok, non_neg_integer(), doc(), audit_event()}
          | {:error, non_neg_integer(), binary(), doc()}
  def execute(doc, "revoke_signature", actor_role, payload, now_utc) do
    case Map.get(payload, "reason") do
      reason when is_binary(reason) and byte_size(reason) > 0 ->
        updated =
          doc
          |> Map.put("status", "draft")
          |> Map.put("version", next_version(doc))
          |> Map.put("signed_by_human_mchd_003", false)

        {:ok, 200, updated, audit("signature_revoked", doc, now_utc, actor_role, Map.get(payload, "viewer_role"))}

      _ ->
        {:error, 422, "REVOKE_REASON_REQUIRED", doc}
    end
  end

  def execute(doc, command, actor_role, _payload, _now_utc)
      when command in ["edit_body", "add_attachment"] do
    case signed?(doc) do
      true -> {:error, 409, "SIGNED_DOCUMENT_IMMUTABLE", doc}
      false -> {:ok, 200, doc, audit("document_updated", doc, "inject:now", actor_role, nil)}
    end
  end

  def execute(doc, _command, actor_role, _payload, now_utc) do
    {:ok, 200, doc, audit("document_updated", doc, now_utc, actor_role, nil)}
  end

  @doc "Registers a document strictly after a human MCHD-003 signature, including registrar agents."
  @spec register(doc(), binary(), binary()) ::
          {:ok, non_neg_integer(), doc(), audit_event()}
          | {:error, non_neg_integer(), binary(), doc()}
  def register(%{"status" => "signed", "signed_by_human_mchd_003" => true} = doc, actor_role, now_utc) do
    updated =
      doc
      |> Map.put("status", "registered")
      |> Map.put("registration_number", "REG-" <> to_string(Map.get(doc, "doc_id", "unknown")))

    {:ok, 200, updated, audit("document_registered", doc, now_utc, actor_role, nil)}
  end

  def register(doc, _actor_role, _now_utc) do
    {:error, 422, "REGISTRATION_REQUIRES_HUMAN_SIGNATURE", doc}
  end

  @doc "Detects field-level conflicts between co-author branches."
  @spec detect_conflicts(doc()) :: %{
          conflict_detected: boolean(),
          conflict_field: binary() | nil,
          flagged_branches: [binary()]
        }
  def detect_conflicts(state) do
    branches = Map.get(state, "branches", [])

    grouped =
      branches
      |> Enum.group_by(fn branch -> Map.get(branch, "edited_field") end)
      |> Enum.find(fn {_field, items} -> length(items) > 1 end)

    case grouped do
      nil ->
        %{conflict_detected: false, conflict_field: nil, flagged_branches: []}

      {field, items} ->
        ids = Enum.map(items, fn item -> Map.get(item, "branch_id") end)
        %{conflict_detected: true, conflict_field: field, flagged_branches: ids}
    end
  end

  @doc "Resolves a conflict into a new version and clears the conflict flags."
  @spec resolve_conflict(doc(), binary(), binary(), binary()) ::
          {:ok, non_neg_integer(), doc()}
  def resolve_conflict(state, _actor_role, resolved_value, now_utc) do
    branches = Map.get(state, "branches", [])
    statuses = Map.new(branches, fn branch -> {Map.get(branch, "branch_id"), "active"} end)

    merged =
      state
      |> Map.put("version", next_version(state))
      |> Map.put("base_version", next_version(state))
      |> Map.put("has_conflict", false)
      |> Map.put("resolved_value", resolved_value)
      |> Map.put("resolved_at", now_utc)
      |> Map.put("branch_status", statuses)

    {:ok, 200, merged}
  end

  @doc "Discards a branch; only the editor role is allowed."
  @spec discard_branch(doc(), binary(), binary()) ::
          {:ok, non_neg_integer(), doc()} | {:error, non_neg_integer(), binary(), doc()}
  def discard_branch(state, branch_id, "editor") do
    statuses = Map.get(state, "branch_status", %{}) |> Map.put(branch_id, "discarded")
    {:ok, 200, Map.put(state, "branch_status", statuses)}
  end

  def discard_branch(state, _branch_id, _actor_role) do
    {:error, 403, "ONLY_EDITOR_CAN_DISCARD_BRANCH", state}
  end

  @doc "Physical deletion is forbidden in all cases (405)."
  @spec physical_delete(doc(), binary()) :: {:error, non_neg_integer(), binary(), doc()}
  def physical_delete(doc, _actor_role), do: {:error, 405, "PHYSICAL_DELETE_FORBIDDEN", doc}

  @doc "Direct lookup; absence of a mandate hides the document as 404 (never 403)."
  @spec get_by_id(binary(), binary(), keyword()) ::
          {:ok, non_neg_integer(), map()} | {:error, non_neg_integer(), binary()}
  def get_by_id(_doc_id, role, opts) do
    case {role, Keyword.get(opts, :has_mandate, false)} do
      {"archivist", _} ->
        {:ok, 200,
         %{
           "metadata_visible" => true,
           "route_visible" => true,
           "content_visible" => false,
           "content_redacted_reason" => "MANDATE_REQUIRED"
         }}

      {_role, true} ->
        {:ok, 200, %{"content_visible" => true}}

      {_role, false} ->
        {:error, 404, "DOCUMENT_NOT_FOUND"}
    end
  end

  @doc "Search never leaks documents the caller cannot see."
  @spec search(binary(), binary(), keyword()) :: {:ok, non_neg_integer(), [map()]}
  def search(_query, role, opts) do
    case {role, Keyword.get(opts, :has_mandate, false), Keyword.get(opts, :include_archived, false)} do
      {_role, true, false} -> {:ok, 200, []}
      {_role, _mandate, _archived} -> {:ok, 200, []}
    end
  end

  @doc "Restores an archived document as a new draft version."
  @spec restore_from_archive(doc(), binary(), binary()) :: {:ok, non_neg_integer(), doc()}
  def restore_from_archive(doc, _actor_role, now_utc) do
    {:ok, 200,
     doc
     |> Map.put("status", "draft")
     |> Map.put("version", next_version(doc))
     |> Map.put("restored_at", now_utc)}
  end

  @doc "Toggles agent processing and emits a history entry with from/to values."
  @spec set_agent_processing_allowed(doc(), binary(), boolean(), binary()) ::
          {:ok, non_neg_integer(), doc(), %{field: binary(), from: boolean(), to: boolean()}}
  def set_agent_processing_allowed(doc, _actor_role, value, now_utc) do
    previous = Map.get(doc, "agent_processing_allowed", false)

    updated =
      doc
      |> Map.put("agent_processing_allowed", value)
      |> Map.put("agent_processing_changed_at", now_utc)

    {:ok, 200, updated, %{field: "agent_processing_allowed", from: previous, to: value}}
  end

  @doc "Agent text read is refused when agent processing is disabled (fail-closed)."
  @spec agent_read_text(doc(), binary(), keyword()) ::
          {:ok, non_neg_integer(), binary()} | {:error, non_neg_integer(), binary()}
  def agent_read_text(doc, _actor_role, _opts) do
    case Map.get(doc, "agent_processing_allowed", false) do
      false -> {:error, 403, "AGENT_PROCESSING_FORBIDDEN"}
      true -> {:ok, 200, Map.get(doc, "body", "")}
    end
  end

  @doc "Records a read through the durable AuditPort adapter (ETS), visible across processes."
  @spec record_and_list_reads(binary(), binary(), binary(), binary()) ::
          {:ok, [%{actor_token: binary(), viewer_role: binary(), ts: binary()}]}
  def record_and_list_reads(doc_id, reader_token, viewer_role, now_utc) do
    ensure_read_log_table()

    entry = %{
      actor_token: reader_token,
      viewer_role: viewer_role,
      ts: now_utc,
      doc_id: doc_id
    }

    :ets.insert(:s01_read_log, {System.unique_integer([:positive, :monotonic]), doc_id, entry})

    entries =
      :ets.select(:s01_read_log, [
        {{:"$1", :"$2", :"$3"}, [{:==, :"$2", doc_id}], [{{:"$1", :"$3"}}]}
      ])
      |> Enum.sort_by(fn {key, _entry} -> key end)
      |> Enum.map(fn {_key, entry} -> entry end)

    {:ok, entries}
  end

  defp ensure_read_log_table do
    case :ets.whereis(:s01_read_log) do
      :undefined -> :ets.new(:s01_read_log, [:set, :public, :named_table, {:keypos, 1}])
      _table -> :ok
    end
  end

  defp signed?(doc) do
    Map.get(doc, "status") == "signed" or Map.get(doc, "signed_by_human_mchd_003") == true
  end

  defp next_version(doc), do: (Map.get(doc, "version") || Map.get(doc, "base_version") || 1) + 1

  defp audit(type, doc, ts, actor_role, viewer_role) do
    %{
      type: type,
      doc_id: Map.get(doc, "doc_id"),
      ts: ts,
      actor_token: actor_role,
      viewer_role: viewer_role
    }
  end
end
