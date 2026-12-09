defmodule FrontierDoc.S01Registry.S01AcceptanceTddTest do
  @moduledoc """
  RED -> GREEN ExUnit acceptance scaffold for S-01 DocumentRegistry (TZ-37 §17).
  Branch: dev/v0.1.0 | ADR-001 (src/ frozen) | ADR-009 (hexagonal ports).

  Run targeted TDD suite (expected RED until Hermes implements lib/frontier_doc/s01_registry/):
      mix test --only s01_s16_tdd
  """

  use ExUnit.Case, async: true

  @moduletag :s01_s16_tdd
  @moduletag :tdd_red_pending

  @contract_path Path.expand("../../../contracts/s01_document_registry_acceptance_v1.json", __DIR__)
  @domain_mod FrontierDoc.S01Registry.Domain.DocumentRegistry
  @ports [
    FrontierDoc.S01Registry.Ports.StoragePort,
    FrontierDoc.S01Registry.Ports.MandatePort,
    FrontierDoc.S01Registry.Ports.AuditPort,
    FrontierDoc.S01Registry.Ports.SignatureVerifierPort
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

  @tag case_id: "S01-T1"
  test "S01-T1: signed document rejects direct text/attachment edit (409) and allows revoke with mandatory reason -> new version",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T1")
    assert_hexagonal_modules_loaded!()

    doc = tc["initial_state"]
    now_utc = tc["green_case"]["payload"]["now_utc"]

    for red <- tc["red_cases"] do
      assert {:error, status, code, unchanged_doc} =
               @domain_mod.execute(doc, red["command"], red["actor_role"], red["payload"], now_utc)

      assert status == red["expected_http_status"]
      assert code == red["expected_error_code"]
      assert unchanged_doc == doc
    end

    green = tc["green_case"]

    assert {:ok, 200, updated_doc, audit_event} =
             @domain_mod.execute(doc, green["command"], green["actor_role"], green["payload"], now_utc)

    assert updated_doc["status"] == green["expected_status"]
    assert updated_doc["version"] == green["expected_version"]
    assert updated_doc["signed_by_human_mchd_003"] == green["expected_signed_by_human_mchd_003"]
    assert audit_event.type == green["expected_audit_event"]
  end

  @tag case_id: "S01-T2"
  test "S01-T2: draft/in_approval registration fails (422); human MCHD 003 signed doc registers via registrar_agent",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T2")
    assert_hexagonal_modules_loaded!()

    for red <- tc["red_cases"] do
      doc = %{
        "status" => red["initial_status"],
        "signed_by_human_mchd_003" => red["signed_by_human_mchd_003"]
      }

      assert {:error, status, code, ^doc} =
               @domain_mod.register(doc, red["actor_role"], "2026-12-08T10:15:00Z")

      assert status == red["expected_http_status"]
      assert code == red["expected_error_code"]
    end

    green = tc["green_case"]

    signed_doc = %{
      "status" => green["initial_status"],
      "signed_by_human_mchd_003" => green["signed_by_human_mchd_003"],
      "mchd_id" => green["mchd_id"]
    }

    assert {:ok, 200, reg_doc, audit_event} =
             @domain_mod.register(signed_doc, green["actor_role"], green["now_utc"])

    assert reg_doc["status"] == green["expected_status"]
    assert is_binary(reg_doc["registration_number"]) and reg_doc["registration_number"] != ""
    assert audit_event.type == green["expected_audit_event"]
  end

  @tag case_id: "S01-T3"
  test "S01-T3: co-author field conflict auto-flagged, resolution creates new version & clears flags, only editor discards branch",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T3")
    assert_hexagonal_modules_loaded!()

    state = tc["initial_state"]
    [red_discard] = tc["red_cases"]

    assert {:error, 403, "ONLY_EDITOR_CAN_DISCARD_BRANCH", ^state} =
             @domain_mod.discard_branch(
               state,
               red_discard["target_branch_id"],
               red_discard["actor_role"]
             )

    green = tc["green_case"]
    conflict_report = @domain_mod.detect_conflicts(state)
    assert conflict_report.conflict_detected == true
    assert conflict_report.conflict_field == green["expected_auto_conflict"]["conflict_field"]

    resolve = green["resolve_command"]

    assert {:ok, 200, merged} =
             @domain_mod.resolve_conflict(
               state,
               resolve["actor_role"],
               resolve["resolved_value"],
               resolve["now_utc"]
             )

    assert merged["version"] == green["expected_after_resolve"]["new_version"]
    assert merged["has_conflict"] == false

    ed = green["editor_discard_command"]

    assert {:ok, 200, discarded_state} =
             @domain_mod.discard_branch(merged, ed["target_branch_id"], ed["actor_role"])

    assert discarded_state["branch_status"][ed["target_branch_id"]] == ed["expected_branch_status"]
  end

  @tag case_id: "S01-T4"
  test "S01-T4: ACL leak test returns 0 search hits and 404 (never 403) on direct ID without mandate",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T4")
    assert_hexagonal_modules_loaded!()

    [red_id, red_search] = tc["red_cases"]

    assert {:error, 404, "DOCUMENT_NOT_FOUND"} =
             @domain_mod.get_by_id(red_id["doc_id"], red_id["actor_role"], has_mandate: false)

    assert {:ok, 200, results} =
             @domain_mod.search(red_search["query"], red_search["actor_role"], has_mandate: false)

    assert results == []

    green = tc["green_case"]

    assert {:ok, 200, doc} =
             @domain_mod.get_by_id(green["doc_id"], green["actor_role"], has_mandate: true)

    assert doc["content_visible"] == true
  end

  @tag case_id: "S01-T5"
  test "S01-T5: physical delete forbidden (405), archive hidden from normal search, archivist sees metadata-only, restore bumps version",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T5")
    assert_hexagonal_modules_loaded!()

    doc = tc["initial_state"]
    [red_del, _red_search] = tc["red_cases"]

    assert {:error, 405, "PHYSICAL_DELETE_FORBIDDEN", ^doc} =
             @domain_mod.physical_delete(doc, red_del["actor_role"])

    assert {:ok, 200, normal_hits} =
             @domain_mod.search(doc["doc_id"], "editor", has_mandate: true, include_archived: false)

    assert normal_hits == []

    arch = tc["green_case"]["archivist_read"]

    assert {:ok, 200, view} =
             @domain_mod.get_by_id(doc["doc_id"], arch["actor_role"], has_mandate: false)

    assert view["metadata_visible"] == true
    assert view["route_visible"] == true
    assert view["content_visible"] == false
    assert view["content_redacted_reason"] == arch["expected_content_redacted_reason"]

    restore = tc["green_case"]["restore_command"]

    assert {:ok, 200, restored} =
             @domain_mod.restore_from_archive(doc, restore["actor_role"], restore["now_utc"])

    assert restored["status"] == restore["expected_status"]
    assert restored["version"] == restore["expected_version"]
  end

  @tag case_id: "S01-T6"
  test "S01-T6: agent_processing_allowed toggle recorded in history, false blocks agent read (403), read log visible to participants",
       %{cases_by_id: cases} do
    tc = Map.fetch!(cases, "S01-T6")
    assert_hexagonal_modules_loaded!()

    doc = tc["initial_state"]
    toggle = tc["green_case"]["toggle_command"]

    assert {:ok, 200, updated_doc, history_entry} =
             @domain_mod.set_agent_processing_allowed(
               doc,
               toggle["actor_role"],
               toggle["value"],
               toggle["now_utc"]
             )

    assert updated_doc["agent_processing_allowed"] == false
    assert history_entry.from == true
    assert history_entry.to == false

    [red_agent] = tc["red_cases"]

    assert {:error, 403, "AGENT_PROCESSING_FORBIDDEN"} =
             @domain_mod.agent_read_text(updated_doc, red_agent["actor_role"], has_mandate: true)

    rl = tc["green_case"]["read_log_check"]

    assert {:ok, read_log} =
             @domain_mod.record_and_list_reads(
               updated_doc["doc_id"],
               rl["reader_token"],
               rl["viewer_role"],
               rl["now_utc"]
             )

    assert Enum.any?(read_log, fn entry -> entry.actor_token == rl["reader_token"] end)
  end
end
