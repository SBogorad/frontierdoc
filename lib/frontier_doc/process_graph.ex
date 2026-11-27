defmodule FrontierDoc.ProcessGraph do
  @moduledoc """
  FrontierDoc v63.0.0 — Layer II Oriented Process Graph (G = <V, E, Sigma>).

  Implements Letter 32 (A2A-V54-PROCESS-GRAPH-PRINCIPLES), unified contract
  `process_graph_v1` (rev. 2, Docs #252/#255-#260/#274), Initiative document
  metadata (Doc #270), and D.A.R.E. Route Audit (Doc #251 Section 4).

  Hard invariants:
  - Layer I (32 Gleam modules / 109 codes / 33 core Lean 4 theorems) is NEVER modified.
  - `process_graph_v1` is a separate Layer II entity linked to documents solely via
    `document_refs` (`%{doc_id, sha256}`) and is NEVER submitted to Layer I Frontier #3.
  - Process graph is NOT a source of legal authority; only Mandate Registry grants
    action rights, and only `human_owner` with MCHD-003 creates `RESOLUTION_SIGNED`.
  - Open World semantics: blank cells in 8-column observations map to `nil` ("unknown").
  - Personal data is strictly tokenized (`pii_token` / `edms_pii_vault`).
  """

  @schema_version "process_graph_v1"
  @default_policy_path "config/process_graph_policy_v63.json"
  @default_max_rework_hops 3
  @default_max_projected_nodes 32
  @default_archive_max_nodes 200
  @default_decay_factor 0.85

  @nav_02_02_allowlist MapSet.new([
                         "AGENT_RECOMMENDATION_DRAFTED",
                         "DECISION_RECORD_TECHNICAL",
                         "PRE_MEETING_SUMMARY",
                         "ARCHIVE_INDEX_EXPORT",
                         "RISK_FORECAST_DIGEST"
                       ])

  @valid_document_kinds ["ORDER", "LETTER", "NORMATIVE"]
  @valid_recipient_kinds ["human_owner", "agent"]
  @valid_origin_sources ["human", "external_robot", "forecast_engine"]
  @valid_dare_basis ["FACT", "CONVENTION", "UNKNOWN"]

  @raw_pii_patterns [
    ~r/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b/,
    ~r/(?<!\d)(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}(?!\d)/,
    ~r/\b\d{3}-\d{3}-\d{3}\s?\d{2}\b/,
    ~r/\b(?:паспорт|серия)\s*\d{2}\s?\d{2}\s*(?:№|номер)?\s*\d{6}\b/iu
  ]

  @type basis_kind :: String.t()

  @doc """
  Creates a new empty `process_graph_v1` snapshot.
  """
  def new(opts \\ []) do
    now = Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())
    valid_from = Keyword.get(opts, :valid_from, now)
    valid_to = Keyword.get(opts, :valid_to, nil)

    graph = %{
      schema_version: @schema_version,
      graph_id: Keyword.get(opts, :graph_id, "pg-" <> random_hex(8)),
      frontier3_eligible: false,
      open_world: true,
      valid_from: valid_from,
      valid_to: valid_to,
      recorded_at: now,
      monte_carlo_profiles_ref: "config/mps_monte_carlo_profiles_v62.json",
      vertices: %{},
      edges: %{},
      observations_8col: [],
      pass_log: [],
      revisions: [],
      document_refs: []
    }

    put_snapshot_hash(graph)
  end

  @doc """
  Loads and validates the canonical policy file `config/process_graph_policy_v63.json`
  (Laplace #277 schema: `monte_carlo_profiles_ref`, `graph_invariants`,
  `exchange_invariants`, `artifact_execution_matrix`, `initiative_document_kinds`).
  """
  def load_policy(path \\ @default_policy_path) do
    with {:ok, raw} <- File.read(path),
         {:ok, decoded} <- decode_json(raw),
         :ok <- validate_canonical_policy(decoded) do
      {:ok, decoded}
    end
  end

  @doc """
  Validates the canonical Laplace `process_graph_policy_v63` schema.
  """
  def validate_canonical_policy(%{
        "schema_version" => "process_graph_policy_v63",
        "monte_carlo_profiles_ref" => mc_ref,
        "graph_invariants" => gi,
        "exchange_invariants" => ei,
        "artifact_execution_matrix" => aem,
        "initiative_document_kinds" => idk
      })
      when is_binary(mc_ref) and is_map(gi) and is_map(ei) and is_map(aem) and is_map(idk) do
    cond do
      Map.get(gi, "layer1_frontier3_isolated") != true ->
        {:error, :INVALID_POLICY_FRONTIER3_ISOLATION}

      get_in(idk, ["ORDER", "agent_addressable"]) != true or
        get_in(idk, ["LETTER", "agent_addressable"]) != false or
          get_in(idk, ["NORMATIVE", "agent_addressable"]) != false ->
        {:error, :INVALID_POLICY_INITIATIVE_KINDS}

      true ->
        :ok
    end
  end

  def validate_canonical_policy(_), do: {:error, :INVALID_POLICY_SCHEMA}

  @doc """
  Imports an 8-column observation table (Letter 32) with Open World semantics.
  Blank cells become `nil` ("unknown"). Supports historical `as_of` date evaluation
  for anchor validity (Doc #260 PG-01).
  """
  def import_8col_observations(graph, rows, opts \\ []) when is_list(rows) do
    as_of = Keyword.get(opts, :as_of, graph.valid_from)
    now = Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())

    Enum.reduce_while(rows, {:ok, graph}, fn row, {:ok, acc} ->
      norm_row = normalize_8col_row(row)

      case validate_no_raw_pii(norm_row) do
        :ok ->
          acc1 = %{acc | observations_8col: acc.observations_8col ++ [norm_row]}
          {:ok, acc2} = ingest_observation_row(acc1, norm_row, as_of, now)
          {:cont, {:ok, put_snapshot_hash(acc2)}}

        {:error, _, _} = err ->
          {:halt, err}
      end
    end)
  end

  @doc """
  Evaluates vertex status (`"candidate"` or `"confirmed"`) at a given `as_of` date.
  Requires >= 2 valid anchors at `as_of` AND non-nil `semantic_confirmed_by`.
  """
  def evaluate_vertex_status(vertex, as_of) do
    valid_anchors = count_valid_anchors(Map.get(vertex, :anchors, %{}), as_of)
    confirmed_by = Map.get(vertex, :semantic_confirmed_by)

    cond do
      Map.get(vertex, :status) == "deprecated" -> "deprecated"
      valid_anchors >= 2 and is_binary(confirmed_by) and byte_size(confirmed_by) > 0 -> "confirmed"
      true -> "candidate"
    end
  end

  @doc """
  Promotes a vertex from `candidate` to `confirmed` (Q-01, PR-F01).
  Requires >= 2 valid anchors at `as_of` and explicit `human_owner` confirmation.
  """
  def confirm_vertex(graph, process_id, human_owner_ref, opts \\ []) do
    as_of = Keyword.get(opts, :as_of, graph.valid_from)
    recorded_at = Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())

    with {:ok, vertex} <- fetch_vertex(graph, process_id),
         :ok <- require_human_ref(human_owner_ref, :PR_F01),
         true <- count_valid_anchors(vertex.anchors, as_of) >= 2 || {:error, :PR_F01} do
      updated = %{vertex | status: "confirmed", semantic_confirmed_by: human_owner_ref}

      revision = %{
        type: "VERTEX_CONFIRMED",
        process_id: process_id,
        confirmed_by: human_owner_ref,
        valid_from: as_of,
        recorded_at: recorded_at
      }

      next_graph =
        graph
        |> put_in([:vertices, process_id], updated)
        |> Map.update!(:revisions, &(&1 ++ [revision]))
        |> put_snapshot_hash()

      {:ok, next_graph}
    end
  end

  @doc """
  Merges two candidate vertices strictly with `human_owner` confirmation (Q-01).
  Preserves `merged_from` append-only history without deleting legacy references.
  """
  def merge_vertices(graph, target_id, source_id, human_owner_ref, opts \\ []) do
    recorded_at = Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())

    with :ok <- require_human_ref(human_owner_ref, :PR_F01),
         {:ok, target} <- fetch_vertex(graph, target_id),
         {:ok, source} <- fetch_vertex(graph, source_id) do
      merged_aliases =
        (target.aliases ++
           source.aliases ++ [%{name: source.canonical_name, source: "merge:" <> source_id, observed_at: recorded_at}])
        |> Enum.uniq_by(&{&1.name, &1.source})

      updated_target = %{
        target
        | aliases: merged_aliases,
          merged_from: Enum.uniq(target.merged_from ++ [source_id | source.merged_from])
      }

      deprecated_source = %{source | status: "deprecated", merged_into: target_id}

      revision = %{
        type: "VERTEX_MERGED",
        target_id: target_id,
        source_id: source_id,
        confirmed_by: human_owner_ref,
        valid_from: Keyword.get(opts, :valid_from, recorded_at),
        recorded_at: recorded_at
      }

      next_graph =
        graph
        |> put_in([:vertices, target_id], updated_target)
        |> put_in([:vertices, source_id], deprecated_source)
        |> Map.update!(:revisions, &(&1 ++ [revision]))
        |> put_snapshot_hash()

      {:ok, next_graph}
    end
  end

  @doc """
  Adds an edge (supports multiple parallel edges and cycles) with D.A.R.E. `basis_kind`
  (`FACT | CONVENTION | UNKNOWN`) and strict `pii_token` validation (`PR-F02`).
  """
  def add_edge(graph, edge_attrs) when is_map(edge_attrs) do
    with :ok <- validate_no_raw_pii(edge_attrs),
         :ok <- validate_basis_kind(Map.get(edge_attrs, :basis_kind, "UNKNOWN")),
         :ok <- validate_action_template(Map.get(edge_attrs, :action_override_template_id)) do
      edge_id = Map.get(edge_attrs, :edge_id) || "edge-" <> random_hex(6)

      edge = %{
        edge_id: edge_id,
        from_process_id: Map.fetch!(edge_attrs, :from_process_id),
        to_process_id: Map.fetch!(edge_attrs, :to_process_id),
        basis_kind: Map.get(edge_attrs, :basis_kind, "UNKNOWN"),
        semantics: Map.get(edge_attrs, :semantics, %{}),
        pii_tokens: Map.get(edge_attrs, :pii_tokens, []),
        executor_role_refs: Map.get(edge_attrs, :executor_role_refs, []),
        action_override_template_id: Map.get(edge_attrs, :action_override_template_id),
        candidate_templates: Map.get(edge_attrs, :candidate_templates, []),
        max_rework_hops: Map.get(edge_attrs, :max_rework_hops, @default_max_rework_hops),
        has_appeal_marker: Map.get(edge_attrs, :has_appeal_marker, false),
        confidence: clamp_confidence(Map.get(edge_attrs, :confidence, 0.75)),
        provenance: Map.get(edge_attrs, :provenance, %{}),
        status: "candidate",
        semantic_confirmed_by: Map.get(edge_attrs, :semantic_confirmed_by),
        mandate_binding_confirmed_by: Map.get(edge_attrs, :mandate_binding_confirmed_by),
        duration_p50_days: Map.get(edge_attrs, :duration_p50_days, 5.0),
        duration_p95_days: Map.get(edge_attrs, :duration_p95_days, 12.0)
      }

      status =
        if is_binary(edge.semantic_confirmed_by) and is_binary(edge.mandate_binding_confirmed_by) do
          "confirmed"
        else
          "candidate"
        end

      next_graph =
        graph
        |> put_in([:edges, edge_id], %{edge | status: status})
        |> put_snapshot_hash()

      {:ok, next_graph, edge_id}
    end
  end

  @doc """
  Confirms an edge with two independent fields (Q-03, PR-09):
  process owner (`semantic_confirmed_by`) and mandate owner (`mandate_binding_confirmed_by`).
  Append-only revision with `valid_from` and `recorded_at`.
  """
  def confirm_edge(graph, edge_id, kind, human_owner_ref, opts \\ [])
      when kind in [:semantic, :mandate_binding] do
    recorded_at = Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())
    valid_from = Keyword.get(opts, :valid_from, recorded_at)

    with :ok <- require_human_ref(human_owner_ref, :PR_F01),
         {:ok, edge} <- fetch_edge(graph, edge_id) do
      updated =
        case kind do
          :semantic -> %{edge | semantic_confirmed_by: human_owner_ref}
          :mandate_binding -> %{edge | mandate_binding_confirmed_by: human_owner_ref}
        end

      final_status =
        if is_binary(updated.semantic_confirmed_by) and is_binary(updated.mandate_binding_confirmed_by) do
          "confirmed"
        else
          "candidate"
        end

      revision = %{
        type: "EDGE_CONFIRMED",
        edge_id: edge_id,
        kind: Atom.to_string(kind),
        confirmed_by: human_owner_ref,
        valid_from: valid_from,
        recorded_at: recorded_at
      }

      next_graph =
        graph
        |> put_in([:edges, edge_id], %{updated | status: final_status})
        |> Map.update!(:revisions, &(&1 ++ [revision]))
        |> put_snapshot_hash()

      {:ok, next_graph}
    end
  end

  @doc """
  Records a cycle traversal pass in the append-only `pass_log` keyed by
  `{edge_id, subject_doc_id}` and computes formal `cycle_class = f(has_appeal_marker, passes, quota)`.
  Fail-closed: returns `{:error, :PR_F04, :CYCLE_LIMIT_EXCEEDED}` when `passes > quota`.
  """
  def record_cycle_pass(graph, edge_id, subject_doc_id, opts \\ []) do
    with {:ok, edge} <- fetch_edge(graph, edge_id) do
      quota = Map.get(edge, :max_rework_hops)

      if not is_integer(quota) or quota < 1 do
        {:error, :PR_F04, :MISSING_OR_INVALID_QUOTA}
      else
        prev_passes =
          Enum.count(graph.pass_log, fn entry ->
            entry.edge_id == edge_id and entry.subject_doc_id == subject_doc_id
          end)

        pass_index = prev_passes + 1
        has_appeal = Keyword.get(opts, :has_appeal_marker, edge.has_appeal_marker)
        cycle_class = classify_cycle(has_appeal, pass_index, quota)

        entry = %{
          edge_id: edge_id,
          subject_doc_id: subject_doc_id,
          pass_index: pass_index,
          cycle_class: cycle_class,
          recorded_at: Keyword.get(opts, :recorded_at, DateTime.utc_now() |> DateTime.to_iso8601())
        }

        next_graph = %{graph | pass_log: graph.pass_log ++ [entry]}

        if cycle_class == "anomalous_escalate" do
          {:error, :PR_F04, :CYCLE_LIMIT_EXCEEDED, next_graph}
        else
          {:ok, cycle_class, pass_index, next_graph}
        end
      end
    end
  end

  @doc """
  Formal cycle classification predicate `f(has_appeal_marker, passes, quota)` (Q-02).
  """
  def classify_cycle(_has_appeal_marker, passes, quota) when passes > quota,
    do: "anomalous_escalate"

  def classify_cycle(true, _passes, _quota), do: "appeal_atk05"
  def classify_cycle(false, passes, _quota) when passes >= 1, do: "rework"
  def classify_cycle(_, _, _), do: "none"

  @doc """
  T2 — Resolves executors for an edge strictly requiring BOTH `semantic_confirmed_by`
  and `mandate_binding_confirmed_by` plus an active Mandate Registry check (PR-09 / PR-F03).
  """
  def resolve_executors(graph, edge_id, mandate_registry_fn)
      when is_function(mandate_registry_fn, 1) do
    with {:ok, edge} <- fetch_edge(graph, edge_id) do
      if edge.status != "confirmed" or
           is_nil(edge.semantic_confirmed_by) or
           is_nil(edge.mandate_binding_confirmed_by) do
        {:error, :PR_F03, :UNCONFIRMED_MANDATE_BINDING}
      else
        authorized = Enum.filter(edge.executor_role_refs, mandate_registry_fn)

        if authorized == [] do
          {:error, :PR_F03, :NO_ACTIVE_MANDATE}
        else
          {:ok, authorized}
        end
      end
    end
  end

  @doc """
  T4 — Computes monotonic `path_confidence = min(edge_conf)` on simple edges and
  `impact_weight = prod(edge_conf * decay_factor)` stopping immediately on any
  revisited edge (`truncated: true`, zero confidence gain in cycles, Q-04).
  """
  def compute_path_metrics(graph, edge_ids, opts \\ []) when is_list(edge_ids) do
    decay = Keyword.get(opts, :decay_factor, @default_decay_factor)
    max_hops = Keyword.get(opts, :max_hops, 16)

    {path_conf, impact_w, visited, truncated} =
      Enum.reduce_while(edge_ids, {1.0, 1.0, MapSet.new(), false}, fn eid, {min_c, imp, seen, _} ->
        cond do
          MapSet.size(seen) >= max_hops ->
            {:halt, {min_c, imp, seen, true}}

          MapSet.member?(seen, eid) ->
            {:halt, {min_c, imp, seen, true}}

          true ->
            case Map.get(graph.edges, eid) do
              nil ->
                {:halt, {0.0, 0.0, seen, true}}

              edge ->
                c = edge.confidence
                next_min = min(min_c, c)
                next_imp = Float.round(imp * c * decay, 6)
                {:cont, {next_min, next_imp, MapSet.put(seen, eid), false}}
            end
        end
      end)

    %{
      path_confidence: if(MapSet.size(visited) == 0, do: 0.0, else: path_conf),
      impact_weight: if(MapSet.size(visited) == 0, do: 0.0, else: impact_w),
      unique_edges_count: MapSet.size(visited),
      truncated: truncated
    }
  end

  @doc """
  T5 — Resolves action template with precedence `edge > vertex_class > default`.
  Returns `{:error, :PR_F05, :AMBIGUOUS_TEMPLATE}` if multiple equal-priority templates exist,
  or `{:error, :PR_F05, :TEMPLATE_OUTSIDE_ALLOWLIST}` if outside `NAV-02-02`.
  """
  def resolve_action_template(graph, edge_id, default_template \\ "DECISION_RECORD_TECHNICAL") do
    with {:ok, edge} <- fetch_edge(graph, edge_id) do
      cond do
        length(edge.candidate_templates) > 1 ->
          {:error, :PR_F05, :AMBIGUOUS_TEMPLATE}

        is_binary(edge.action_override_template_id) ->
          verify_allowlist_template(edge.action_override_template_id)

        true ->
          vertex = Map.get(graph.vertices, edge.from_process_id, %{})
          tpl = Map.get(vertex, :default_action_template_id) || default_template
          verify_allowlist_template(tpl)
      end
    end
  end

  @doc """
  Builds deterministic tree projection for M2 (`mode: :prompt`, cap 32 regular nodes)
  or offline capsule export (`mode: :archive`, cap 200 regular nodes).
  Sort order: `(depth asc, confidence desc, process_id asc)`.
  `CYCLE_REF` entries live in a separate `cycle_refs` list and do NOT consume regular node slots.
  """
  def project_tree(graph, root_process_id, opts \\ []) do
    mode = Keyword.get(opts, :mode, :prompt)
    depth_limit = Keyword.get(opts, :depth, 1) |> min(2) |> max(1)

    max_nodes =
      case mode do
        :archive -> Keyword.get(opts, :max_nodes, @default_archive_max_nodes)
        _ -> Keyword.get(opts, :max_nodes, @default_max_projected_nodes)
      end

    {nodes, edges, cycle_refs, omitted_edges} =
      bfs_project(graph, root_process_id, depth_limit, max_nodes)

    %{
      mode: Atom.to_string(mode),
      graph_snapshot_hash: graph.snapshot_hash,
      root_process_id: root_process_id,
      depth: depth_limit,
      max_nodes: max_nodes,
      nodes: nodes,
      edges: edges,
      cycle_refs: cycle_refs,
      truncated: omitted_edges != [],
      omitted_edge_ids: omitted_edges
    }
  end

  @doc """
  D.A.R.E. Route Audit & Recombine (Doc #251 Section 4):
  Separates edges into `FACT`, `CONVENTION`, and `UNKNOWN`, and calculates quantitative
  p50 / p95 reduction when `CONVENTION` edges are removed.
  """
  def audit_route_dare(graph) do
    edges = Map.values(graph.edges)

    counts =
      Enum.reduce(edges, %{"FACT" => 0, "CONVENTION" => 0, "UNKNOWN" => 0}, fn e, acc ->
        Map.update(acc, e.basis_kind, 1, &(&1 + 1))
      end)

    baseline_p50 = Enum.reduce(edges, 0.0, fn e, acc -> acc + e.duration_p50_days end)
    baseline_p95 = Enum.reduce(edges, 0.0, fn e, acc -> acc + e.duration_p95_days end)

    recombined_edges = Enum.reject(edges, &(&1.basis_kind == "CONVENTION"))
    recombined_p50 = Enum.reduce(recombined_edges, 0.0, fn e, acc -> acc + e.duration_p50_days end)
    recombined_p95 = Enum.reduce(recombined_edges, 0.0, fn e, acc -> acc + e.duration_p95_days end)

    %{
      counts: counts,
      baseline: %{p50_days: Float.round(baseline_p50, 2), p95_days: Float.round(baseline_p95, 2)},
      recombined_facts_only: %{
        edge_ids: Enum.map(recombined_edges, & &1.edge_id),
        p50_days: Float.round(recombined_p50, 2),
        p95_days: Float.round(recombined_p95, 2),
        p50_gain_days: Float.round(baseline_p50 - recombined_p50, 2),
        p95_gain_days: Float.round(baseline_p95 - recombined_p95, 2)
      },
      unknown_requires_human_review: edges |> Enum.filter(&(&1.basis_kind == "UNKNOWN")) |> Enum.map(& &1.edge_id)
    }
  end

  @doc """
  Validates Initiative document metadata (Doc #270 + Zed #274 Section 3):
  - `document_kind`: `"ORDER" | "LETTER" | "NORMATIVE"`
  - `recipient_kind`: `"human_owner" | "agent"` (for `"agent"`, ONLY `"ORDER"` is allowed!)
  - `origin_source`: `"human" | "external_robot" | "forecast_engine"`
  - `agent_policy`: `%{allow_approval, allow_execution, instructions_nl, lifecycle_nl, process_refs}`
  - `draft_ttl_sec`: nil or positive integer (TTL expiry marks status `"EXPIRED"` append-only).
  """
  def validate_initiative_document(attrs) when is_map(attrs) do
    doc_kind = Map.get(attrs, :document_kind) || Map.get(attrs, "document_kind")
    recip_kind = Map.get(attrs, :recipient_kind) || Map.get(attrs, "recipient_kind") || "human_owner"
    origin = Map.get(attrs, :origin_source) || Map.get(attrs, "origin_source") || "human"
    ttl = Map.get(attrs, :draft_ttl_sec) || Map.get(attrs, "draft_ttl_sec")
    agent_policy = Map.get(attrs, :agent_policy) || Map.get(attrs, "agent_policy") || %{}

    cond do
      doc_kind not in @valid_document_kinds ->
        {:error, :INVALID_DOCUMENT_KIND}

      recip_kind not in @valid_recipient_kinds ->
        {:error, :INVALID_RECIPIENT_KIND}

      recip_kind == "agent" and doc_kind != "ORDER" ->
        {:error, :AGENT_RECIPIENT_ORDER_ONLY}

      origin not in @valid_origin_sources ->
        {:error, :INVALID_ORIGIN_SOURCE}

      not is_nil(ttl) and (not is_integer(ttl) or ttl <= 0) ->
        {:error, :INVALID_DRAFT_TTL_SEC}

      true ->
        {:ok,
         %{
           document_kind: doc_kind,
           recipient_kind: recip_kind,
           legal_force: doc_kind in ["LETTER", "NORMATIVE"],
           origin_source: origin,
           draft_ttl_sec: ttl,
           ttl_expiration_status: "EXPIRED",
           temporary_folder: folder_for_document_kind(doc_kind),
           agent_policy: %{
             allow_approval:
               truthy(Map.get(agent_policy, :allow_approval, Map.get(agent_policy, "allow_approval", false))),
             allow_execution:
               truthy(Map.get(agent_policy, :allow_execution, Map.get(agent_policy, "allow_execution", false))),
             instructions_nl: Map.get(agent_policy, :instructions_nl, Map.get(agent_policy, "instructions_nl", "")),
             lifecycle_nl: Map.get(agent_policy, :lifecycle_nl, Map.get(agent_policy, "lifecycle_nl", "")),
             process_refs: Map.get(agent_policy, :process_refs, Map.get(agent_policy, "process_refs", []))
           }
         }}
    end
  end

  def folder_for_document_kind("ORDER"), do: "Поручения"
  def folder_for_document_kind("LETTER"), do: "Письма"
  def folder_for_document_kind("NORMATIVE"), do: "Нормативные документы"

  # --- Private helpers ---

  defp normalize_8col_row(row) when is_map(row) do
    %{
      prev_process: blank_to_nil(get_field(row, :prev_process)),
      input_data: blank_to_nil(get_field(row, :input_data)),
      current_process: blank_to_nil(get_field(row, :current_process)),
      executors: blank_to_nil(get_field(row, :executors)),
      info_system: blank_to_nil(get_field(row, :info_system)),
      regulations: blank_to_nil(get_field(row, :regulations)),
      output_data: blank_to_nil(get_field(row, :output_data)),
      next_process: blank_to_nil(get_field(row, :next_process)),
      source_ref: blank_to_nil(get_field(row, :source_ref)),
      valid_from: blank_to_nil(get_field(row, :valid_from)),
      valid_to: blank_to_nil(get_field(row, :valid_to)),
      basis_kind: blank_to_nil(get_field(row, :basis_kind)) || "UNKNOWN",
      confirmed_by: blank_to_nil(get_field(row, :confirmed_by))
    }
  end

  defp ingest_observation_row(graph, row, as_of, now) do
    {graph1, cur_id} = upsert_vertex_from_row(graph, row.current_process, row, as_of, now)

    graph2 =
      if is_binary(row.prev_process) and is_binary(cur_id) do
        {g_prev, prev_id} = upsert_vertex_from_name(graph1, row.prev_process, row.source_ref, now)
        add_observed_edge(g_prev, prev_id, cur_id, row, now)
      else
        graph1
      end

    graph3 =
      if is_binary(row.next_process) and is_binary(cur_id) do
        {g_next, next_id} = upsert_vertex_from_name(graph2, row.next_process, row.source_ref, now)
        add_observed_edge(g_next, cur_id, next_id, row, now)
      else
        graph2
      end

    {:ok, graph3}
  end

  defp upsert_vertex_from_row(graph, nil, _row, _as_of, _now), do: {graph, nil}

  defp upsert_vertex_from_row(graph, name, row, as_of, now) do
    anchors = build_anchors(row)
    pid = canonical_process_id(name, anchors)

    existing = Map.get(graph.vertices, pid)

    vertex =
      case existing do
        nil ->
          v = %{
            process_id: pid,
            canonical_name: name,
            aliases: [%{name: name, source: row.source_ref || "obs_8col", observed_at: now}],
            process_class: "observed",
            anchors: anchors,
            status: "candidate",
            semantic_confirmed_by: row.confirmed_by,
            merged_from: [],
            default_action_template_id: "DECISION_RECORD_TECHNICAL",
            monte_carlo_profile_id: "mps_overall"
          }

          %{v | status: evaluate_vertex_status(v, as_of)}

        v ->
          merged_aliases =
            (v.aliases ++ [%{name: name, source: row.source_ref || "obs_8col", observed_at: now}])
            |> Enum.uniq_by(&{&1.name, &1.source})

          v2 = %{v | aliases: merged_aliases, anchors: Map.merge(v.anchors, anchors)}
          %{v2 | status: evaluate_vertex_status(v2, as_of)}
      end

    {put_in(graph, [:vertices, pid], vertex), pid}
  end

  defp upsert_vertex_from_name(graph, name, source_ref, now) do
    pid = "proc-" <> (:crypto.hash(:sha256, String.downcase(name)) |> Base.encode16(case: :lower) |> binary_part(0, 12))

    case Map.get(graph.vertices, pid) do
      nil ->
        v = %{
          process_id: pid,
          canonical_name: name,
          aliases: [%{name: name, source: source_ref || "obs_8col", observed_at: now}],
          process_class: "observed",
          anchors: %{},
          status: "candidate",
          semantic_confirmed_by: nil,
          merged_from: [],
          default_action_template_id: "DECISION_RECORD_TECHNICAL",
          monte_carlo_profile_id: "mps_overall"
        }

        {put_in(graph, [:vertices, pid], v), pid}

      _ ->
        {graph, pid}
    end
  end

  defp add_observed_edge(graph, from_id, to_id, row, now) do
    edge_key = "#{from_id}->#{to_id}:#{row.regulations || "open"}:#{row.source_ref || "obs"}"
    edge_id = "edge-" <> (:crypto.hash(:sha256, edge_key) |> Base.encode16(case: :lower) |> binary_part(0, 12))

    edge = %{
      edge_id: edge_id,
      from_process_id: from_id,
      to_process_id: to_id,
      basis_kind: if(row.basis_kind in @valid_dare_basis, do: row.basis_kind, else: "UNKNOWN"),
      semantics: %{
        input_data: row.input_data,
        output_data: row.output_data,
        info_system: row.info_system,
        active_norm_ref: row.regulations
      },
      pii_tokens: [],
      executor_role_refs: if(is_binary(row.executors), do: String.split(row.executors, "|", trim: true), else: []),
      action_override_template_id: nil,
      candidate_templates: [],
      max_rework_hops: @default_max_rework_hops,
      has_appeal_marker: false,
      confidence: 0.75,
      provenance: %{source_ref: row.source_ref, observed_at: now},
      status: "candidate",
      semantic_confirmed_by: nil,
      mandate_binding_confirmed_by: nil,
      duration_p50_days: 5.0,
      duration_p95_days: 12.0
    }

    put_in(graph, [:edges, edge_id], edge)
  end

  defp build_anchors(row) do
    anchors = %{}

    anchors =
      if is_binary(row.regulations) do
        Map.put(anchors, :active_norm_ref, %{
          value: row.regulations,
          valid_from: row.valid_from,
          valid_to: row.valid_to
        })
      else
        anchors
      end

    anchors =
      if is_binary(row.info_system) do
        Map.put(anchors, :target_is_id, %{
          value: row.info_system,
          valid_from: row.valid_from,
          valid_to: row.valid_to
        })
      else
        anchors
      end

    if is_binary(row.input_data) and is_binary(row.output_data) do
      Map.put(anchors, :io_signature, %{
        value: row.input_data <> "->" <> row.output_data,
        valid_from: row.valid_from,
        valid_to: row.valid_to
      })
    else
      anchors
    end
  end

  defp count_valid_anchors(anchors, as_of) when is_map(anchors) do
    Enum.count(anchors, fn {_k, anchor} -> anchor_valid_at?(anchor, as_of) end)
  end

  defp anchor_valid_at?(%{value: val} = anchor, as_of) when is_binary(val) and byte_size(val) > 0 do
    vf = Map.get(anchor, :valid_from)
    vt = Map.get(anchor, :valid_to)

    cond do
      is_nil(as_of) -> true
      is_binary(vf) and as_of < vf -> false
      is_binary(vt) and as_of > vt -> false
      true -> true
    end
  end

  defp anchor_valid_at?(_, _), do: false

  defp canonical_process_id(name, anchors) do
    norm = get_in(anchors, [:active_norm_ref, :value])
    sys = get_in(anchors, [:target_is_id, :value])

    key =
      if is_binary(norm) and is_binary(sys) do
        "canon:" <> String.downcase(norm) <> "|" <> String.downcase(sys)
      else
        "name:" <> String.downcase(name)
      end

    "proc-" <> (:crypto.hash(:sha256, key) |> Base.encode16(case: :lower) |> binary_part(0, 12))
  end

  defp bfs_project(graph, root_id, depth_limit, max_nodes) do
    all_edges = Map.values(graph.edges)

    case Map.get(graph.vertices, root_id) do
      nil ->
        {[], [], [], []}

      root_v ->
        initial_node = %{process_id: root_id, canonical_name: root_v.canonical_name, depth: 0, confidence: 1.0}

        do_bfs(
          graph,
          all_edges,
          [{root_id, 0}],
          MapSet.new([root_id]),
          [initial_node],
          [],
          [],
          [],
          depth_limit,
          max_nodes
        )
    end
  end

  defp do_bfs(_graph, _all_edges, [], _visited, nodes, edges, cycles, omitted, _dl, _max),
    do: {nodes, edges, cycles, omitted}

  defp do_bfs(graph, all_edges, [{curr_id, depth} | rest], visited, nodes, edges, cycles, omitted, dl, max_nodes) do
    if depth >= dl do
      do_bfs(graph, all_edges, rest, visited, nodes, edges, cycles, omitted, dl, max_nodes)
    else
      outgoing =
        all_edges
        |> Enum.filter(&(&1.from_process_id == curr_id))
        |> Enum.sort_by(fn e -> {depth + 1, -e.confidence, e.to_process_id, e.edge_id} end)

      {q2, vis2, n2, e2, c2, om2} =
        Enum.reduce(outgoing, {rest, visited, nodes, edges, cycles, omitted}, fn edge, {q, vis, ns, es, cs, om} ->
          target = edge.to_process_id

          cond do
            MapSet.member?(vis, target) ->
              cycle_ref = %{
                type: "CYCLE_REF",
                edge_id: edge.edge_id,
                from_process_id: curr_id,
                to_process_id: target,
                cycle_class: classify_cycle(edge.has_appeal_marker, 1, edge.max_rework_hops)
              }

              {q, vis, ns, es, cs ++ [cycle_ref], om}

            length(ns) >= max_nodes ->
              {q, vis, ns, es, cs, om ++ [edge.edge_id]}

            true ->
              v = Map.get(graph.vertices, target, %{canonical_name: target})

              node_entry = %{
                process_id: target,
                canonical_name: v.canonical_name,
                depth: depth + 1,
                confidence: edge.confidence
              }

              {q ++ [{target, depth + 1}], MapSet.put(vis, target), ns ++ [node_entry], es ++ [edge.edge_id], cs, om}
          end
        end)

      do_bfs(graph, all_edges, q2, vis2, n2, e2, c2, om2, dl, max_nodes)
    end
  end

  defp validate_no_raw_pii(data) do
    text = inspect(data)

    if Enum.any?(@raw_pii_patterns, &Regex.match?(&1, text)) do
      {:error, :PR_F02, :RAW_PII_DETECTED}
    else
      :ok
    end
  end

  defp validate_basis_kind(kind) when kind in @valid_dare_basis, do: :ok
  defp validate_basis_kind(_), do: {:error, :PR_F05, :INVALID_DARE_BASIS}

  defp validate_action_template(nil), do: :ok

  defp validate_action_template(tpl) do
    case verify_allowlist_template(tpl) do
      {:ok, _} -> :ok
      err -> err
    end
  end

  defp verify_allowlist_template(tpl) do
    if MapSet.member?(@nav_02_02_allowlist, tpl) do
      {:ok, tpl}
    else
      {:error, :PR_F05, :TEMPLATE_OUTSIDE_ALLOWLIST}
    end
  end

  defp fetch_vertex(graph, id) do
    case Map.get(graph.vertices, id) do
      nil -> {:error, :VERTEX_NOT_FOUND}
      v -> {:ok, v}
    end
  end

  defp fetch_edge(graph, id) do
    case Map.get(graph.edges, id) do
      nil -> {:error, :EDGE_NOT_FOUND}
      e -> {:ok, e}
    end
  end

  defp require_human_ref(ref, _code) when is_binary(ref) and byte_size(ref) > 0, do: :ok
  defp require_human_ref(_, code), do: {:error, code}

  defp put_snapshot_hash(graph) do
    payload = Map.delete(graph, :snapshot_hash)
    Map.put(graph, :snapshot_hash, canonical_sha256(payload))
  end

  defp canonical_sha256(term) do
    :crypto.hash(:sha256, :erlang.term_to_binary(term))
    |> Base.encode16(case: :lower)
  end

  defp decode_json(raw) do
    if Code.ensure_loaded?(Jason) do
      Jason.decode(raw)
    else
      {:error, :JASON_UNAVAILABLE}
    end
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(val) when is_binary(val) do
    trimmed = String.trim(val)
    if trimmed == "", do: nil, else: trimmed
  end

  defp blank_to_nil(val), do: val

  defp get_field(map, key) do
    Map.get(map, key, Map.get(map, Atom.to_string(key)))
  end

  defp clamp_confidence(c) when is_number(c), do: c |> max(0.0) |> min(1.0)
  defp clamp_confidence(_), do: 0.0

  defp truthy(true), do: true
  defp truthy("true"), do: true
  defp truthy(_), do: false

  defp random_hex(n) do
    :crypto.strong_rand_bytes(n) |> Base.encode16(case: :lower)
  end
end
