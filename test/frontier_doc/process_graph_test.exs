defmodule FrontierDoc.ProcessGraphTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.ProcessGraph

  test "PG-01: imports 8-column observations with Open World nil and historical as_of anchor evaluation" do
    rows = [
      %{
        prev_process: "Поступление инициативы",
        input_data: "Проект указа",
        current_process: "Согласование тарифа МПС",
        executors: "Департамент ЖД",
        info_system: "Архив МПС",
        regulations: "ПСЗРИ-III Устав 1885",
        output_data: "Заключение",
        next_process: "Утверждение",
        source_ref: "PSZRI-1885-3055",
        valid_from: "1885-06-12",
        valid_to: "1917-10-25",
        basis_kind: "FACT",
        confirmed_by: "human_owner:minister"
      },
      %{
        prev_process: "",
        input_data: " ",
        current_process: "Регистрация с пустыми ячейками",
        executors: "",
        info_system: "",
        regulations: "Норма без ИС",
        output_data: "",
        next_process: "",
        source_ref: "PSZRI-1902-001",
        valid_from: "1902-01-01",
        valid_to: "1917-10-25"
      }
    ]

    {:ok, g_hist} =
      ProcessGraph.new(valid_from: "1902-01-01") |> ProcessGraph.import_8col_observations(rows, as_of: "1902-01-01")

    assert g_hist.frontier3_eligible == false
    assert Enum.any?(Map.values(g_hist.vertices), &(&1.status == "confirmed"))

    # Empty strings normalized to nil (Open World)
    second_obs = Enum.at(g_hist.observations_8col, 1)
    assert second_obs.prev_process == nil
    assert second_obs.info_system == nil

    # Same historical anchors evaluated in 2026-11-27 yield candidate (expired anchors)
    {:ok, g_now} =
      ProcessGraph.new(valid_from: "2026-11-27") |> ProcessGraph.import_8col_observations(rows, as_of: "2026-11-27")

    assert Enum.all?(Map.values(g_now.vertices), &(&1.status == "candidate"))
  end

  test "PR-F01 negative: cannot promote candidate vertex with fewer than 2 valid anchors" do
    rows = [
      %{
        current_process: "Одноякорный процесс",
        regulations: "Норма-1",
        valid_from: "2026-01-01",
        valid_to: "2027-01-01"
      }
    ]

    {:ok, g} =
      ProcessGraph.new(valid_from: "2026-11-26") |> ProcessGraph.import_8col_observations(rows, as_of: "2026-11-26")

    [pid] = Map.keys(g.vertices)
    assert {:error, :PR_F01} = ProcessGraph.confirm_vertex(g, pid, "human_owner:001", as_of: "2026-11-26")
  end

  test "PR-F02 negative: rejects raw PII in observation or edge" do
    g = ProcessGraph.new()

    assert {:error, :PR_F02, :RAW_PII_DETECTED} =
             ProcessGraph.add_edge(g, %{
               from_process_id: "p1",
               to_process_id: "p2",
               semantics: %{note: "contact +7 (999) 123-45-67"}
             })
  end

  test "PR-F03 negative: T2 executor resolution fails without both semantic and mandate confirmations" do
    g = ProcessGraph.new()

    {:ok, g1, eid} =
      ProcessGraph.add_edge(g, %{from_process_id: "p1", to_process_id: "p2", executor_role_refs: ["role:clerk"]})

    {:ok, g2} = ProcessGraph.confirm_edge(g1, eid, :semantic, "human_owner:proc")
    assert {:error, :PR_F03, :UNCONFIRMED_MANDATE_BINDING} = ProcessGraph.resolve_executors(g2, eid, fn _ -> true end)
  end

  test "PG-03 / PR-F04 negative: cycle limit exceeded returns CYCLE_LIMIT_EXCEEDED and path confidence is monotonic" do
    g = ProcessGraph.new()

    {:ok, g1, eid} =
      ProcessGraph.add_edge(g, %{from_process_id: "p1", to_process_id: "p2", max_rework_hops: 2, confidence: 0.8})

    {:ok, g2, eid2} =
      ProcessGraph.add_edge(g1, %{from_process_id: "p2", to_process_id: "p1", max_rework_hops: 2, confidence: 0.9})

    metrics = ProcessGraph.compute_path_metrics(g2, [eid, eid2, eid])
    assert metrics.path_confidence == 0.8
    assert metrics.truncated == true
    assert metrics.unique_edges_count == 2

    {:ok, "rework", 1, g3} = ProcessGraph.record_cycle_pass(g2, eid, "doc-1")
    {:ok, "rework", 2, g4} = ProcessGraph.record_cycle_pass(g3, eid, "doc-1")
    assert {:error, :PR_F04, :CYCLE_LIMIT_EXCEEDED, _g5} = ProcessGraph.record_cycle_pass(g4, eid, "doc-1")
  end

  test "PG-04 / PR-F05 negative: ambiguous templates on edge return AMBIGUOUS_TEMPLATE" do
    g = ProcessGraph.new()

    {:ok, g1, eid} =
      ProcessGraph.add_edge(g, %{
        from_process_id: "p1",
        to_process_id: "p2",
        candidate_templates: ["DECISION_RECORD_TECHNICAL", "RISK_FORECAST_DIGEST"]
      })

    assert {:error, :PR_F05, :AMBIGUOUS_TEMPLATE} = ProcessGraph.resolve_action_template(g1, eid)
  end

  test "PG-05: prompt projection caps at 32 regular nodes and keeps CYCLE_REF separate" do
    g0 = ProcessGraph.new()

    root_v = %{
      process_id: "p-00",
      canonical_name: "Root",
      aliases: [],
      process_class: "hub",
      anchors: %{},
      status: "candidate",
      semantic_confirmed_by: nil,
      merged_from: [],
      default_action_template_id: "DECISION_RECORD_TECHNICAL",
      monte_carlo_profile_id: "mps_overall"
    }

    g1 = put_in(g0, [:vertices, "p-00"], root_v)

    g2 =
      Enum.reduce(1..40, g1, fn i, acc ->
        pid = "p-" <> String.pad_leading(Integer.to_string(i), 2, "0")
        v = %{root_v | process_id: pid, canonical_name: "Node #{i}"}
        acc1 = put_in(acc, [:vertices, pid], v)
        {:ok, acc2, _} = ProcessGraph.add_edge(acc1, %{from_process_id: "p-00", to_process_id: pid, confidence: 0.9})
        acc2
      end)

    {:ok, g3, _} =
      ProcessGraph.add_edge(g2, %{
        from_process_id: "p-00",
        to_process_id: "p-00",
        has_appeal_marker: true,
        confidence: 0.95
      })

    proj = ProcessGraph.project_tree(g3, "p-00", mode: :prompt, depth: 1)

    assert length(proj.nodes) == 32
    assert length(proj.cycle_refs) == 1
    assert hd(proj.cycle_refs).cycle_class == "appeal_atk05"
    assert proj.truncated == true
  end

  test "D.A.R.E. route audit removes CONVENTION edges and computes p50/p95 gain" do
    g0 = ProcessGraph.new()

    {:ok, g1, _} =
      ProcessGraph.add_edge(g0, %{
        from_process_id: "p1",
        to_process_id: "p2",
        basis_kind: "FACT",
        duration_p50_days: 10.0,
        duration_p95_days: 20.0
      })

    {:ok, g2, _} =
      ProcessGraph.add_edge(g1, %{
        from_process_id: "p2",
        to_process_id: "p3",
        basis_kind: "CONVENTION",
        duration_p50_days: 15.0,
        duration_p95_days: 35.0
      })

    {:ok, g3, _} =
      ProcessGraph.add_edge(g2, %{
        from_process_id: "p3",
        to_process_id: "p4",
        basis_kind: "UNKNOWN",
        duration_p50_days: 5.0,
        duration_p95_days: 10.0
      })

    audit = ProcessGraph.audit_route_dare(g3)
    assert audit.baseline.p50_days == 30.0
    assert audit.recombined_facts_only.p50_days == 15.0
    assert audit.recombined_facts_only.p50_gain_days == 15.0
    assert length(audit.unknown_requires_human_review) == 1
  end

  test "Initiative #270: agent recipient allowed ONLY for ORDER, rejected for LETTER" do
    assert {:ok, rec} =
             ProcessGraph.validate_initiative_document(%{
               document_kind: "ORDER",
               recipient_kind: "agent",
               origin_source: "external_robot",
               draft_ttl_sec: 3600,
               agent_policy: %{allow_approval: true, allow_execution: true}
             })

    assert rec.temporary_folder == "Поручения"
    assert rec.ttl_expiration_status == "EXPIRED"

    assert {:error, :AGENT_RECIPIENT_ORDER_ONLY} =
             ProcessGraph.validate_initiative_document(%{
               document_kind: "LETTER",
               recipient_kind: "agent"
             })
  end

  test "PR-F02 negative: rejects compact +79991234567 phone format" do
    g = ProcessGraph.new()

    assert {:error, :PR_F02, :RAW_PII_DETECTED} =
             ProcessGraph.add_edge(g, %{
               from_process_id: "p1",
               to_process_id: "p2",
               semantics: %{note: "tel +79991234567"}
             })
  end

  test "load_policy reads canonical Laplace config/process_graph_policy_v63.json" do
    assert {:ok, policy} = ProcessGraph.load_policy("config/process_graph_policy_v63.json")
    assert policy["monte_carlo_profiles_ref"] == "config/mps_monte_carlo_profiles_v62.json"
    assert policy["graph_invariants"]["max_rework_hops"] == 3
    assert policy["exchange_invariants"]["max_projected_nodes"] == 32
  end
end
