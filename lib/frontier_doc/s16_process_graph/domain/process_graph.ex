defmodule FrontierDoc.S16ProcessGraph.Domain.ProcessGraph do
  @moduledoc """
  S-16 ProcessGraph domain (TZ-39 §17), pure core behind ADR-009 ports.

  Forward-only traversal breaks cycles, deduplicates by process code and
  propagates the maximum decaying confidence. Analysis is stateless: no
  snapshots are stored and no events are emitted. Raw personal data is
  rejected by the 152-FZ DLP gate; UI is explicitly out of scope in v1.
  """

  @type graph :: %{nodes: map(), edges: [map()]}
  @type scope_item :: %{code: binary(), confidence: float()}

  @doc "Creates an empty process graph."
  @spec new() :: graph()
  def new, do: %{nodes: %{}, edges: []}

  @doc "Number of unique process nodes."
  @spec node_count(graph()) :: non_neg_integer()
  def node_count(graph), do: map_size(graph.nodes)

  @doc "Returns one node by its external code."
  @spec get_node(graph(), binary()) :: map() | nil
  def get_node(graph, code), do: Map.get(graph.nodes, code)

  @doc "Imports a batch by external code: duplicates are overwritten, origin is forced to import."
  @spec import_nodes(graph(), [map()]) :: graph()
  def import_nodes(graph, batch) do
    Enum.reduce(batch, graph, fn
      %{"code" => code, "name" => name}, acc ->
        put_in(acc.nodes[code], %{code: code, name: name, origin: :import})

      %{code: code, name: name}, acc when is_atom(code) ->
        put_in(acc.nodes[Atom.to_string(code)], %{code: Atom.to_string(code), name: name, origin: :import})

      _other, acc ->
        acc
    end)
  end

  @doc "Marks a node as manually edited; a later import overwrites it again."
  @spec manual_edit_node(graph(), binary(), binary()) :: graph()
  def manual_edit_node(graph, code, name) do
    case Map.get(graph.nodes, code) do
      nil -> graph
      node -> put_in(graph.nodes[code], %{node | name: name, origin: :manual})
    end
  end

  @doc "Builds a graph from a JSON reference specification (nodes and edges)."
  @spec from_spec([map()], [map()]) :: graph()
  def from_spec(nodes, edges) do
    graph = import_nodes(new(), nodes)

    prepared =
      Enum.map(edges, fn edge ->
        %{
          "src" => Map.get(edge, "src"),
          "dst" => Map.get(edge, "dst"),
          "decay" => Map.get(edge, "decay", 1.0),
          "origin" => Map.get(edge, "origin", "import")
        }
      end)

    %{graph | edges: prepared}
  end

  @doc "Forward-only scope with maximum decaying confidence, cycle-safe and deduplicated."
  @spec compute_forward_scope(graph(), [binary()]) :: [scope_item()]
  def compute_forward_scope(graph, seeds) do
    initial = Map.new(seeds, fn seed -> {seed, 1.0} end)

    initial
    |> relax(graph)
    |> Enum.map(fn {code, confidence} -> %{code: code, confidence: confidence} end)
    |> Enum.sort_by(fn %{code: code, confidence: confidence} -> {-confidence, code} end)
  end

  @doc "Analyzes a request without storing snapshots or emitting events."
  @spec analyze_request(graph(), map(), binary()) :: {:ok, map()}
  def analyze_request(graph, opts, now_utc) do
    case Map.get(opts, :port_error) do
      nil ->
        seeds = Map.get(opts, :seed_codes, [])
        scope = compute_forward_scope(graph, seeds)
        state = if scope == [], do: :no_links, else: :has_links
        effects = if state == :has_links, do: Enum.map(scope, &effect/1), else: []

        {:ok,
         %{
           state: state,
           effects: effects,
           snapshot_stored: false,
           events_emitted: 0,
           org_forecast_present: false,
           analyzed_at: now_utc
         }}

      _port_error ->
        {:ok,
         %{
           state: :not_analyzed,
           effects: [],
           snapshot_stored: false,
           events_emitted: 0,
           org_forecast_present: false,
           analyzed_at: now_utc
         }}
    end
  end

  @doc "Analyzes and writes a complete audit entry; never emits an org-wide forecast."
  @spec analyze_with_audit(graph(), map(), binary()) :: {:ok, map(), map()}
  def analyze_with_audit(graph, opts, now_utc) do
    {:ok, response} = analyze_request(graph, opts, now_utc)

    digest = :crypto.hash(:sha256, :erlang.term_to_binary(canonical_graph(graph))) |> Base.encode16()
    {seq, prev_hash} = next_audit_link()

    audit = %{
      actor: Map.get(opts, :actor),
      ts: now_utc,
      doc_id: Map.get(opts, :doc_id),
      stage: Map.get(opts, :stage),
      graph_state_sha256: digest,
      result_state: response.state,
      result_sha256: :crypto.hash(:sha256, :erlang.term_to_binary(response)) |> Base.encode16(),
      seq: seq,
      prev_hash: prev_hash
    }

    :ets.insert(:s16_audit_chain, {seq, digest, prev_hash})
    {:ok, %{response | org_forecast_present: false}, audit}
  end

  # Канонизация: сортируем и узлы, и рёбра перед сериализацией, чтобы тот же
  # граф, собранный в другом порядке, давал одинаковый graph_state_sha256 (F6).
  defp canonical_graph(graph) do
    nodes =
      graph.nodes
      |> Enum.sort_by(fn {code, _node} -> code end)

    edges =
      graph.edges
      |> Enum.sort_by(fn edge ->
        {Map.get(edge, "src", ""), Map.get(edge, "dst", ""), Map.get(edge, "decay", 1.0)}
      end)

    %{nodes: nodes, edges: edges}
  end

  defp next_audit_link do
    ensure_audit_table()

    seq =
      case :ets.select(:s16_audit_chain, [{{:"$1", :_, :_}, [], [:"$1"]}]) do
        [] -> 1
        values -> Enum.max(values) + 1
      end

    prev_hash =
      case :ets.lookup(:s16_audit_chain, seq - 1) do
        [{_seq, digest, _prev}] -> digest
        [] -> "0000000000000000000000000000000000000000000000000000000000000000"
      end

    {seq, prev_hash}
  end

  defp ensure_audit_table do
    case :ets.whereis(:s16_audit_chain) do
      :undefined -> :ets.new(:s16_audit_chain, [:set, :public, :named_table])
      _table -> :ok
    end
  end

  @doc "152-FZ DLP and S-01 access gate, fail-closed in both dimensions."
  @spec evaluate_guarded(keyword()) ::
          {:ok, non_neg_integer(), %{dlp_passed: true}}
          | {:error, non_neg_integer(), binary()}
  def evaluate_guarded(opts) do
    case Keyword.get(opts, :has_s01_access, false) do
      false ->
        {:error, 404, "DOCUMENT_ACCESS_DENIED_OR_NOT_FOUND"}

      true ->
        case FrontierDoc.AiFirewall.contains_raw_pii?(Keyword.get(opts, :text, nil)) do
          true -> {:error, 422, "DLP_RAW_PII_REJECTED"}
          false -> {:ok, 200, %{dlp_passed: true}}
        end
    end
  end

  defp effect(%{code: code}) do
    %{code: code, effect_text: "Free-text impact for downstream process " <> code <> "."}
  end

  defp edges_from(graph, code) do
    Enum.filter(graph.edges, fn edge -> Map.get(edge, "src") == code end)
  end

  defp relax(best, graph) do
    candidate =
      Enum.reduce(best, best, fn {code, confidence}, acc ->
        Enum.reduce(edges_from(graph, code), acc, fn edge, inner ->
          target = Map.get(edge, "dst")
          value = Float.round(confidence * Map.get(edge, "decay", 1.0), 10)

          case Map.get(inner, target) do
            nil -> Map.put(inner, target, value)
            old when value > old -> Map.put(inner, target, value)
            _old -> inner
          end
        end)
      end)

    case candidate == best do
      true -> best
      false -> relax(candidate, graph)
    end
  end
end
