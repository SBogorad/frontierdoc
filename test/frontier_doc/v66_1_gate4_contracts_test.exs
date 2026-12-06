defmodule FrontierDoc.V661Gate4ContractsTest do
  use ExUnit.Case, async: true

  @pkg_root Path.expand("../..", __DIR__)
  @required_data_attrs MapSet.new([
                         "data-scenario-id",
                         "data-mode",
                         "data-actual-codes",
                         "data-expected-codes",
                         "data-result",
                         "data-timestamp"
                       ])
  @required_sections MapSet.new([
                       "documents_and_sign",
                       "orders_and_budget",
                       "ai_assistant_and_control",
                       "audit_map_and_scenarios"
                     ])

  defp load_json!(rel_path) do
    @pkg_root
    |> Path.join(rel_path)
    |> File.read!()
    |> Jason.decode!()
  end

  defp has_forbidden_key?(map, key) when is_map(map) do
    Map.has_key?(map, key) or Enum.any?(Map.values(map), &has_forbidden_key?(&1, key))
  end

  defp has_forbidden_key?(list, key) when is_list(list) do
    Enum.any?(list, &has_forbidden_key?(&1, key))
  end

  defp has_forbidden_key?(_, _), do: false

  defp validate_scenarios(doc, valid_case_ids) do
    errors = []

    errors =
      if has_forbidden_key?(doc, "expected_codes"),
        do: ["FORBIDDEN_EXPECTED_CODES" | errors],
        else: errors

    rc = Map.get(doc, "result_card_contract", %{})

    errors =
      if MapSet.new(Map.get(rc, "required_data_attributes", [])) != @required_data_attrs,
        do: ["MISSING_DATA_ATTRS" | errors],
        else: errors

    errors =
      if MapSet.new(Map.get(rc, "allowed_verdict_sources", [])) != MapSet.new(["gleam-runtime", "beam-runtime"]),
        do: ["BAD_VERDICT_SOURCES" | errors],
        else: errors

    sections =
      doc
      |> get_in(["ui_layout_contract", "sections"])
      |> List.wrap()
      |> Enum.map(& &1["id"])
      |> MapSet.new()

    errors =
      if sections != @required_sections,
        do: ["BAD_UI_SECTIONS" | errors],
        else: errors

    Enum.reduce(Map.get(doc, "scenarios", []), errors, fn scn, acc ->
      apl = Map.get(scn, "agent_policy_level_expected")
      acc = if is_integer(apl) and apl in 0..3, do: acc, else: ["BAD_AGENT_POLICY_LEVEL" | acc]

      steps = Map.get(scn, "steps", [])
      hgs = Map.get(scn, "human_gate_step")
      gate_step = Enum.find(steps, &(&1["step"] == hgs))
      acc = if gate_step && gate_step["actor"] == "human", do: acc, else: ["BAD_HUMAN_GATE_STEP" | acc]

      Enum.reduce(steps, acc, fn st, s_acc ->
        cid = Map.get(st, "corpus_case_id")
        if MapSet.member?(valid_case_ids, cid), do: s_acc, else: ["UNKNOWN_CORPUS_CASE_ID:#{cid}" | s_acc]
      end)
    end)
  end

  defp validate_ui_bridge(doc) do
    sp = Map.get(doc, "sign_profile_modules", [])
    nip = Map.get(doc, "not_in_profile", [])

    cond do
      doc["sign_profile_count"] != 13 or length(sp) != 13 -> ["BAD_SIGN_PROFILE_COUNT"]
      doc["engine_module_count"] != 32 or length(sp) + length(nip) != 32 -> ["BAD_ENGINE_COUNT"]
      not MapSet.disjoint?(MapSet.new(sp), MapSet.new(nip)) -> ["OVERLAPPING_MODULES"]
      true -> []
    end
  end

  defp validate_sync_index(doc) do
    if doc["next_number"] == doc["max_message_number"] + 1,
      do: [],
      else: ["BROKEN_NEXT_NUMBER"]
  end

  defp validate_comments(doc) do
    Enum.flat_map(Map.get(doc, "comments", []), fn c ->
      expected_resolved = c["status"] == "resolved"

      if c["status"] in ["open", "resolved"] and c["resolved"] == expected_resolved,
        do: [],
        else: ["COMMENT_STATUS_MISMATCH"]
    end)
  end

  test "GREEN baseline: interactive_scenarios_v1, ui_bridge_modules_v1, sync_index_v1, gdocs_comments_v1" do
    scenarios = load_json!("contracts/interactive_scenarios_v1.json")
    bridge = load_json!("contracts/ui_bridge_modules_v1.json")
    sync_idx = load_json!("fixtures/sync_index_v1_sample.json")
    comments = load_json!("fixtures/gdocs_comments_export_v1_sample.json")

    valid_ids =
      MapSet.new(["DG-E-001", "DG-E-005", "DG-E-091", "PC-01", "PC-13", "PC-14", "PC-20", "PC-24", "PC-25", "PC-26"])

    assert validate_scenarios(scenarios, valid_ids) == []
    assert validate_ui_bridge(bridge) == []
    assert validate_sync_index(sync_idx) == []
    assert validate_comments(comments) == []
  end

  test "RED mutations M1-M8: native BEAM control mutations fail closed" do
    scenarios = load_json!("contracts/interactive_scenarios_v1.json")
    bridge = load_json!("contracts/ui_bridge_modules_v1.json")
    sync_idx = load_json!("fixtures/sync_index_v1_sample.json")
    comments = load_json!("fixtures/gdocs_comments_export_v1_sample.json")

    valid_ids =
      MapSet.new(["DG-E-001", "DG-E-005", "DG-E-091", "PC-01", "PC-13", "PC-14", "PC-20", "PC-24", "PC-25", "PC-26"])

    # M1: forbidden expected_codes
    m1 = put_in(scenarios, ["scenarios", Access.at(0), "expected_codes"], ["UIC-IRS-30301-CUMULATIVE"])
    assert "FORBIDDEN_EXPECTED_CODES" in validate_scenarios(m1, valid_ids)

    # M2: unknown corpus_case_id
    m2 = put_in(scenarios, ["scenarios", Access.at(0), "steps", Access.at(0), "corpus_case_id"], "DG-E-999")
    assert Enum.any?(validate_scenarios(m2, valid_ids), &String.starts_with?(&1, "UNKNOWN_CORPUS_CASE_ID"))

    # M3: invalid agent_policy_level_expected
    m3 = put_in(scenarios, ["scenarios", Access.at(0), "agent_policy_level_expected"], 5)
    assert "BAD_AGENT_POLICY_LEVEL" in validate_scenarios(m3, valid_ids)

    # M4: missing data-result attribute
    m4 = update_in(scenarios, ["result_card_contract", "required_data_attributes"], &List.delete(&1, "data-result"))
    assert "MISSING_DATA_ATTRS" in validate_scenarios(m4, valid_ids)

    # M5: ui_bridge_modules_v1 literal 18
    m5 = Map.put(bridge, "sign_profile_count", 18)
    assert "BAD_SIGN_PROFILE_COUNT" in validate_ui_bridge(m5)

    # M7: sync_index broken next_number
    m7 = Map.put(sync_idx, "next_number", sync_idx["max_message_number"])
    assert "BROKEN_NEXT_NUMBER" in validate_sync_index(m7)

    # M8: gdocs comments status/resolved mismatch
    m8 = put_in(comments, ["comments", Access.at(0), "status"], "resolved")
    assert "COMMENT_STATUS_MISMATCH" in validate_comments(m8)
  end
end
