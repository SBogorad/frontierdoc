defmodule FrontierDoc.IaAndTabelGuard do
  @moduledoc """
  Runtime Guard for Static IA (`IA-01..IA-12`, `ia_version: "1.0-static"`)
  and MPS Table of Ranks Signatory Authority (v59.0.0).

  Directly mirrors `formal/IaAndTabelInvariants.lean` (`IT-01..IT-10`) and
  `priv/ui/mps_time_machine.js` (`SIGNATORY_NOT_HUMAN`, `INSUFFICIENT_TABEL_RANK`).
  100% Clean-Room MIT, Zero-PII, Layer I (`src/*.gleam`) untouched.
  """

  @forbidden_nav0202_events MapSet.new(["RESOLUTION_SIGNED", "RESOLUTION_CLOSED"])
  @expected_roots ["NAV-01", "NAV-02", "NAV-03", "NAV-04"]

  @doc """
  Validates signatory authority for a step against Table of Ranks rules (`IT-06..IT-09`).
  Smaller `tabel_class` means higher rank (Class 2 = Minister, Class 14 = lowest, 99 = AI).
  """
  @spec validate_signatory(map() | nil, map()) ::
          {:ok, :allowed}
          | {:error, :unknown_role | :signatory_not_human | :insufficient_tabel_rank}
  def validate_signatory(nil, _step), do: {:error, :unknown_role}

  def validate_signatory(role, step) when is_map(role) and is_map(step) do
    legal_act = Map.get(step, :legal_act, Map.get(step, "legal_act", false))
    can_sign = Map.get(role, :can_sign_legal, Map.get(role, "can_sign_legal", false))
    signer_class = Map.get(role, :tabel_class, Map.get(role, "tabel_class", 99))
    req_class = Map.get(step, :required_min_class, Map.get(step, "required_min_class", 14))

    cond do
      not legal_act ->
        {:ok, :allowed}

      not can_sign ->
        {:error, :signatory_not_human}

      signer_class > req_class ->
        {:error, :insufficient_tabel_rank}

      true ->
        {:ok, :allowed}
    end
  end

  @doc """
  Validates whether an event is permitted inside a given IA node (`IT-04`).
  """
  @spec validate_nav_event(String.t(), String.t()) :: :ok | {:error, :legal_effect_forbidden_in_nav0202}
  def validate_nav_event("NAV-02-02", event) when is_binary(event) do
    if MapSet.member?(@forbidden_nav0202_events, event) do
      {:error, :legal_effect_forbidden_in_nav0202}
    else
      :ok
    end
  end

  def validate_nav_event(_nav_id, _event), do: :ok

  @doc """
  Audits a decoded `config/workspace_ia.json` map against static IA invariants (`IT-01..IT-05`).
  """
  @spec validate_ia_config(map()) :: {:ok, map()} | {:error, [atom()]}
  def validate_ia_config(cfg) when is_map(cfg) do
    nodes = Map.get(cfg, "nodes", [])
    root_ids = Enum.map(nodes, &Map.get(&1, "id"))
    child_count = Enum.reduce(nodes, 0, fn n, acc -> acc + length(Map.get(n, "children", [])) end)
    nav04 = Enum.find(nodes, &(Map.get(&1, "id") == "NAV-04"))
    archive_policy = Map.get(cfg, "archive_policy", %{})
    role_scope = Map.get(cfg, "role_availability_scope", [])

    errors =
      []
      |> maybe_add(Map.get(cfg, "ia_version") != "1.0-static", :invalid_ia_version)
      |> maybe_add(Map.get(cfg, "static_only") != true, :not_static_only)
      |> maybe_add(root_ids != @expected_roots, :invalid_root_nodes)
      |> maybe_add(child_count != 7, :invalid_child_count)
      |> maybe_add(role_scope != ["NAV-04"], :invalid_role_scope)
      |> maybe_add(Map.get(archive_policy, "archive_node_in_nav_04") != false, :archive_node_in_nav04_forbidden)
      |> maybe_add(nav04 == nil or Map.get(nav04, "children", [:bad]) != [], :nav04_must_have_no_children)

    case errors do
      [] ->
        {:ok,
         %{
           ia_version: Map.get(cfg, "ia_version"),
           root_count: length(nodes),
           child_count: child_count,
           total_nodes: length(nodes) + child_count
         }}

      list ->
        {:error, Enum.reverse(list)}
    end
  end

  defp maybe_add(errors, true, code), do: [code | errors]
  defp maybe_add(errors, false, _code), do: errors
end
