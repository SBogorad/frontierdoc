defmodule FrontierDoc.IaAndTabelGuardTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.IaAndTabelGuard

  test "IT-06: AI assistant is blocked from signing any legal act" do
    ai = %{role_id: "ai_assistant", tabel_class: 99, can_sign_legal: false}
    step = %{legal_act: true, required_min_class: 14}
    assert IaAndTabelGuard.validate_signatory(ai, step) == {:error, :signatory_not_human}
  end

  test "IT-07 & IT-08: Table of Ranks blocks junior class and approves equal/senior class" do
    station_master = %{role_id: "station_master", tabel_class: 9, can_sign_legal: true}
    minister = %{role_id: "minister_mps", tabel_class: 2, can_sign_legal: true}
    council_chair = %{role_id: "railway_council_chair", tabel_class: 3, can_sign_legal: true}

    senior_step = %{legal_act: true, required_min_class: 3}

    assert IaAndTabelGuard.validate_signatory(station_master, senior_step) ==
             {:error, :insufficient_tabel_rank}

    assert IaAndTabelGuard.validate_signatory(council_chair, senior_step) == {:ok, :allowed}
    assert IaAndTabelGuard.validate_signatory(minister, senior_step) == {:ok, :allowed}
  end

  test "IT-09: Non-legal technical step can be offloaded to AI assistant" do
    ai = %{role_id: "ai_assistant", tabel_class: 99, can_sign_legal: false}
    tech_step = %{legal_act: false, required_min_class: 5}
    assert IaAndTabelGuard.validate_signatory(ai, tech_step) == {:ok, :allowed}
  end

  test "unknown role is rejected fail-closed" do
    assert IaAndTabelGuard.validate_signatory(nil, %{legal_act: false}) == {:error, :unknown_role}
  end

  test "IT-04: NAV-02-02 strictly forbids RESOLUTION_SIGNED and RESOLUTION_CLOSED" do
    assert IaAndTabelGuard.validate_nav_event("NAV-02-02", "RESOLUTION_SIGNED") ==
             {:error, :legal_effect_forbidden_in_nav0202}

    assert IaAndTabelGuard.validate_nav_event("NAV-02-02", "RESOLUTION_CLOSED") ==
             {:error, :legal_effect_forbidden_in_nav0202}

    assert IaAndTabelGuard.validate_nav_event("NAV-02-02", "ASSISTANT_SUMMARY_READY") == :ok
    assert IaAndTabelGuard.validate_nav_event("NAV-02-01", "RESOLUTION_SIGNED") == :ok
  end

  test "IT-01..IT-03: validates ratified static IA structure (11 nodes, NAV-04 only role-restricted)" do
    valid_ia = %{
      "ia_version" => "1.0-static",
      "static_only" => true,
      "role_availability_scope" => ["NAV-04"],
      "archive_policy" => %{"archive_node_in_nav_04" => false},
      "nodes" => [
        %{"id" => "NAV-01", "children" => [%{"id" => "NAV-01-01"}, %{"id" => "NAV-01-02"}, %{"id" => "NAV-01-03"}]},
        %{"id" => "NAV-02", "children" => [%{"id" => "NAV-02-01"}, %{"id" => "NAV-02-02"}]},
        %{"id" => "NAV-03", "children" => [%{"id" => "NAV-03-01"}, %{"id" => "NAV-03-02"}]},
        %{"id" => "NAV-04", "children" => []}
      ]
    }

    assert {:ok, %{root_count: 4, child_count: 7, total_nodes: 11}} =
             IaAndTabelGuard.validate_ia_config(valid_ia)

    broken_ia = put_in(valid_ia["archive_policy"]["archive_node_in_nav_04"], true)

    assert {:error, [:archive_node_in_nav04_forbidden]} =
             IaAndTabelGuard.validate_ia_config(broken_ia)
  end
end
