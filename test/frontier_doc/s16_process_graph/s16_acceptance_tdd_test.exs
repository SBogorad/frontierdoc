defmodule FrontierDoc.S16ProcessGraph.S16AcceptanceTddTest do
  @moduledoc """
  RED -> GREEN ExUnit acceptance scaffold for S-16 ProcessGraph (TZ-39 §17).
  Branch: dev/v0.1.0 | ADR-001 (src/ frozen) | ADR-009 (hexagonal ports).
  UI in v1 is explicitly excluded per TZ-39 §4.2.

  Run targeted TDD suite (expected RED until Hermes implements lib/frontier_doc/s16_process_graph/):
      mix test --only s01_s16_tdd
  """

  use ExUnit.Case, async: true

  @moduletag :s01_s16_tdd
  @moduletag :tdd_red_pending

  @contract_path Path.expand("../../../contracts/s16_process_graph_acceptance_v1.json", __DIR__)
  @domain_mod FrontierDoc.S16ProcessGraph.Domain.ProcessGraph
  @ports [
    FrontierDoc.S16ProcessGraph.Ports.GraphStorePort,
    FrontierDoc.S16ProcessGraph.Ports.DocumentAccessPort,
    FrontierDoc.S16ProcessGraph.Ports.EffectGeneratorPort,
    FrontierDoc.S16ProcessGraph.Ports.DlpGatePort,
    FrontierDoc.S16ProcessGraph.Ports.AuditPort
  ]

  setup_all do
    contract = @contract_path |> File.read!() |> Jason.decode!()
    cases_by_id = Map.new(contract["test_cases"], fn tc -> {tc["id"], tc} end)
    {:ok, contract: contract, cases_by_id: cases_by_id}
  end

  defp assert_hexagonal_modules_loaded! do
    assert Code.ensure_loaded?(@domain_mod),
           "RED (expected before implementation): #{@domain_mod} is not implemented yet"

    Enum.each(@ports, fn port_mod ->
      assert Code.ensure_loaded?(port_mod),
             "RED (expected before implementation): hexagonal port #{port_mod} is missing"
    end)
  end

  @tag case_id: "S16-T1"
  test "S16-T1: re-import by external code creates 0 duplicates and overwrites manual edits to origin=import",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T1")
    assert_hexagonal_modules_loaded!()

    [red] = tc["red_cases"]
    graph = @domain_mod.import_nodes(@domain_mod.new(), red["import_batch"])
    assert @domain_mod.node_count(graph) == red["expected_unique_count"]

    green = tc["green_case"]

    final_graph =
      Enum.reduce(green["steps"], @domain_mod.new(), fn step, acc ->
        case step["action"] do
          "import" ->
            @domain_mod.import_nodes(acc, [%{"code" => step["code"], "name" => step["name"]}])

          "manual_edit" ->
            @domain_mod.manual_edit_node(acc, step["code"], step["name"])
        end
      end)

    assert @domain_mod.node_count(final_graph) == green["expected_node_count"]
    node = @domain_mod.get_node(final_graph, green["expected_final_node"]["code"])
    assert node.name == green["expected_final_node"]["name"]
    assert node.origin == :import
  end

  @tag case_id: "S16-T2"
  test "S16-T2: forward-only traversal on cyclic + diamond graph terminates, excludes predecessors, deduplicates, orders by decaying confidence",
       %{contract: contract, cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T2")
    assert_hexagonal_modules_loaded!()

    g_spec = contract["reference_graphs"][tc["graph_ref"]]
    graph = @domain_mod.from_spec(g_spec["nodes"], g_spec["edges"])

    scope = @domain_mod.compute_forward_scope(graph, g_spec["seed_codes"])
    codes = Enum.map(scope, & &1.code)
    confidences = Enum.map(scope, &Float.round(&1.confidence, 4))

    assert codes == tc["green_case"]["expected_ordered_codes"]
    assert confidences == tc["green_case"]["expected_confidences"]
    assert length(codes) == length(Enum.uniq(codes))

    for forbidden <- g_spec["excluded_codes"] do
      refute forbidden in codes
    end
  end

  @tag case_id: "S16-T3"
  test "S16-T3: distinguishes has_links / no_links / not_analyzed, recomputes live on graph edit, stores 0 snapshots and emits 0 events",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T3")
    assert_hexagonal_modules_loaded!()

    [red] = tc["red_cases"]

    assert {:ok, resp_err} =
             @domain_mod.analyze_request(
               @domain_mod.new(),
               %{doc_id: "doc-1", stage: :approval, port_error: red["port_error"]},
               "2026-12-08T12:00:00Z"
             )

    assert resp_err.state == :not_analyzed
    assert resp_err.snapshot_stored == false
    assert resp_err.events_emitted == 0

    g0 = @domain_mod.new()

    assert {:ok, resp_empty} =
             @domain_mod.analyze_request(
               g0,
               %{doc_id: "doc-1", stage: :approval, seed_codes: []},
               "2026-12-08T12:01:00Z"
             )

    assert resp_empty.state == :no_links

    g1 = @domain_mod.import_nodes(g0, [%{"code" => "P-200", "name" => "New Process"}])

    assert {:ok, resp_found} =
             @domain_mod.analyze_request(
               g1,
               %{doc_id: "doc-1", stage: :approval, seed_codes: ["P-200"]},
               "2026-12-08T12:02:00Z"
             )

    assert resp_found.state == :has_links
    assert resp_found.snapshot_stored == false
    assert resp_found.events_emitted == 0
  end

  @tag case_id: "S16-T4"
  test "S16-T4: free-text effect generated per process on has_links (no fixed scale) and empty on no_links",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T4")
    assert_hexagonal_modules_loaded!()

    assert {:ok, resp_none} =
             @domain_mod.analyze_request(
               @domain_mod.new(),
               %{doc_id: "doc-4", stage: :approval, seed_codes: []},
               "2026-12-08T12:10:00Z"
             )

    assert resp_none.state == :no_links
    assert resp_none.effects == []

    green = tc["green_case"]
    nodes = Enum.map(green["scope_codes"], fn c -> %{"code" => c, "name" => c} end)
    graph = @domain_mod.import_nodes(@domain_mod.new(), nodes)

    assert {:ok, resp_links} =
             @domain_mod.analyze_request(
               graph,
               %{doc_id: "doc-4", stage: :approval, seed_codes: green["scope_codes"]},
               "2026-12-08T12:11:00Z"
             )

    assert resp_links.state == :has_links
    assert length(resp_links.effects) == green["expected_effect_texts_count"]

    for eff <- resp_links.effects do
      assert is_binary(eff.effect_text) and byte_size(eff.effect_text) > 0
      refute Map.has_key?(eff, :fixed_scale)
    end
  end

  @tag case_id: "S16-T5"
  test "S16-T5: no S-01 access fails closed (404) and raw PII (FIO/SNILS/passport) fails closed via 152-FZ DLP gate (422)",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T5")
    assert_hexagonal_modules_loaded!()

    for red <- tc["red_cases"] do
      assert {:error, status, code} =
               @domain_mod.evaluate_guarded(
                 has_s01_access: red["has_s01_access"],
                 text: red["text"],
                 now_utc: "2026-12-08T12:20:00Z"
               )

      assert status == red["expected_http_status"]
      assert code == red["expected_error_code"]
    end

    green = tc["green_case"]

    assert {:ok, 200, %{dlp_passed: true}} =
             @domain_mod.evaluate_guarded(
               has_s01_access: green["has_s01_access"],
               text: green["text"],
               now_utc: "2026-12-08T12:21:00Z"
             )
  end

  @tag case_id: "S16-T6"
  test "S16-T6: approval, execution, and S-38 requests write complete audit entries and never emit org-wide forecast",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S16-T6")
    assert_hexagonal_modules_loaded!()

    green = tc["green_case"]
    graph = @domain_mod.import_nodes(@domain_mod.new(), [%{"code" => "P-A", "name" => "Proc A"}])

    entries =
      Enum.map(green["stages"], fn stage ->
        assert {:ok, resp, audit} =
                 @domain_mod.analyze_with_audit(
                   graph,
                   %{actor: "agent_or_s38", doc_id: "doc-6", stage: stage, seed_codes: ["P-A"]},
                   "2026-12-08T12:30:00Z"
                 )

        assert resp.org_forecast_present == false
        audit
      end)

    assert length(entries) == green["expected_audit_entries_count"]

    for entry <- entries, field <- green["required_audit_fields"] do
      assert Map.has_key?(entry, String.to_atom(field)) or Map.has_key?(entry, field)
    end
  end
end
