defmodule FrontierDoc.PotentialGuardTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.PotentialGuard

  test "sanitize_profile strips sensitive personal fields fail-closed" do
    raw = %{
      "employee_id" => "emp-4096",
      "role" => "analyst",
      "skills" => ["routing", "analytics"],
      "health_status" => "redacted",
      "salary_rub" => 150_000,
      "family_status" => "married",
      "phone" => "+79000000000"
    }

    clean = PotentialGuard.sanitize_profile(raw)
    assert clean.employee_id == "emp-4096"
    assert clean.skills == ["routing", "analytics"]
    refute Map.has_key?(clean, :health_status)
    refute Map.has_key?(clean, :salary_rub)
    refute Map.has_key?(clean, :family_status)
    refute Map.has_key?(clean, :phone)
  end

  test "evaluate_assignment blocks routine interruption during active focus window" do
    profile = %{employee_id: "emp-1", daily_capacity_min: 480, assigned_min: 120, focus_window_active: true}
    task = %{id: "t-routine", category: "routine", duration_min: 20, urgent: false}

    assert {:deny, :focus_window_protected, meta} = PotentialGuard.evaluate_assignment(profile, task)
    assert meta.suggested_action == :auto_draft_or_defer
  end

  test "evaluate_assignment enforces 85% overload cap" do
    profile = %{employee_id: "emp-star", daily_capacity_min: 480, assigned_min: 390}
    task = %{id: "t-heavy", category: "core", duration_min: 30}

    assert {:deny, :overload_cap_exceeded, meta} = PotentialGuard.evaluate_assignment(profile, task)
    assert meta.cap_min == 408
    assert meta.projected_min == 420
  end

  test "evaluate_assignment allows task within safe load window" do
    profile = %{employee_id: "emp-2", daily_capacity_min: 480, assigned_min: 180}
    task = %{id: "t-ok", category: "core", duration_min: 60}

    assert {:allow, meta} = PotentialGuard.evaluate_assignment(profile, task)
    assert meta.remaining_safe_min == 168
  end

  test "recommend_tasks selects top 3 potential tasks and offloads routine" do
    profile = %{
      employee_id: "emp-3",
      skills: ["audit", "routing"],
      growth_skills: ["simulation"],
      daily_capacity_min: 480,
      assigned_min: 60
    }

    tasks = [
      %{id: "r1", category: "routine", duration_min: 35},
      %{id: "r2", category: "routine", duration_min: 25},
      %{id: "c1", category: "core", duration_min: 90, impact: 3, required_skills: ["audit", "simulation"]},
      %{id: "c2", category: "core", duration_min: 60, impact: 2, required_skills: ["routing"]},
      %{id: "c3", category: "core", duration_min: 60, impact: 1, required_skills: ["docs"]},
      %{id: "c4", category: "core", duration_min: 180, impact: 1, required_skills: ["other"]}
    ]

    plan = PotentialGuard.recommend_tasks(profile, tasks)
    assert length(plan.focus_tasks) == 3
    assert hd(plan.focus_tasks).id == "c1"
    assert length(plan.routine_offload) == 2
    assert plan.saved_routine_min == 60
    assert length(plan.deferred) == 1
  end

  test "check_team_fairness detects star-performer overload and skew" do
    team = [
      %{employee_id: "a", daily_capacity_min: 480, assigned_min: 240},
      %{employee_id: "b", daily_capacity_min: 480, assigned_min: 240},
      %{employee_id: "star", daily_capacity_min: 480, assigned_min: 432}
    ]

    report = PotentialGuard.check_team_fairness(team)
    assert report.status == :rebalance_required
    assert "star" in report.overloaded_ids
    assert "star" in report.skewed_ids
  end

  describe "PotentialGuardRouter HTTP API" do
    import Plug.Test
    alias FrontierDoc.Web.PotentialGuardRouter

    @opts PotentialGuardRouter.init([])

    test "POST /evaluate blocks routine during focus window and strips sensitive fields" do
      payload = %{
        "profile" => %{
          "employee_id" => "emp-vps-1",
          "daily_capacity_min" => 480,
          "assigned_min" => 120,
          "focus_window_active" => true,
          "health_status" => "secret",
          "salary_rub" => 150_000
        },
        "task" => %{"id" => "t-r", "category" => "routine", "duration_min" => 20, "urgent" => false}
      }

      conn =
        conn(:post, "/evaluate", payload)
        |> Map.put(:body_params, payload)
        |> PotentialGuardRouter.call(@opts)

      assert conn.status == 200
      body = Jason.decode!(conn.resp_body)
      assert body["decision"] == "deny"
      assert body["code"] == "focus_window_protected"
      refute String.contains?(conn.resp_body, "health_status")
      refute String.contains?(conn.resp_body, "salary_rub")
    end

    test "POST /recommend returns top 3 focus tasks and saved routine minutes" do
      payload = %{
        "profile" => %{
          "employee_id" => "emp-vps-2",
          "skills" => ["routing"],
          "daily_capacity_min" => 480,
          "assigned_min" => 60
        },
        "tasks" => [
          %{"id" => "r1", "category" => "routine", "duration_min" => 30},
          %{"id" => "c1", "category" => "core", "duration_min" => 90, "impact" => 3, "required_skills" => ["routing"]}
        ]
      }

      conn =
        conn(:post, "/recommend", payload)
        |> Map.put(:body_params, payload)
        |> PotentialGuardRouter.call(@opts)

      assert conn.status == 200
      body = Jason.decode!(conn.resp_body)
      assert body["saved_routine_min"] == 30
      assert length(body["focus_tasks"]) == 1
    end

    test "POST /fairness detects overloaded specialist" do
      payload = %{
        "profiles" => [
          %{"employee_id" => "a", "daily_capacity_min" => 480, "assigned_min" => 240},
          %{"employee_id" => "b", "daily_capacity_min" => 480, "assigned_min" => 240},
          %{"employee_id" => "star", "daily_capacity_min" => 480, "assigned_min" => 432}
        ]
      }

      conn =
        conn(:post, "/fairness", payload)
        |> Map.put(:body_params, payload)
        |> PotentialGuardRouter.call(@opts)

      assert conn.status == 200
      body = Jason.decode!(conn.resp_body)
      assert body["status"] == "rebalance_required"
      assert "star" in body["overloaded_ids"]
    end
  end
end
