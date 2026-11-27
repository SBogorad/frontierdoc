defmodule FrontierDoc.DeadlineRiskForecasterTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.DeadlineRiskForecaster

  test "DR-01..DR-04: risk_score_bp bounds, completed, past-due, and load monotonicity" do
    assert DeadlineRiskForecaster.risk_score_bp(0, 5, 9500) == 0
    assert DeadlineRiskForecaster.risk_score_bp(3, 0, 1000) == 10_000
    assert DeadlineRiskForecaster.risk_score_bp(100, 1, 10_000) == 10_000

    low_load = DeadlineRiskForecaster.risk_score_bp(4, 6, 3000)
    high_load = DeadlineRiskForecaster.risk_score_bp(4, 6, 8500)
    assert low_load <= high_load
    assert high_load <= 10_000
  end

  test "DR-05: cascade delay propagates monotonically from upstream to downstream" do
    tasks = [
      %{
        id: "T-UP",
        assignee: "eng_1",
        remaining_work_days: 8,
        remaining_calendar_days: 3,
        task_load_bp: 1500
      },
      %{
        id: "T-DOWN",
        assignee: "eng_2",
        remaining_work_days: 2,
        remaining_calendar_days: 5,
        depends_on: ["T-UP"],
        task_load_bp: 1000
      }
    ]

    loads = %{"eng_1" => 8500, "eng_2" => 4000}
    res = DeadlineRiskForecaster.forecast(tasks, loads, trials: 100, seed: 42)

    up = Enum.find(res.task_forecasts, &(&1.id == "T-UP"))
    down = Enum.find(res.task_forecasts, &(&1.id == "T-DOWN"))

    assert up.expected_total_slip_days > 0
    assert down.upstream_delay_days == up.expected_total_slip_days
    assert down.expected_total_slip_days >= down.upstream_delay_days
  end

  test "DR-06: reassignment suggestions strictly respect 85% (8500 bp) cap" do
    tasks = [
      %{
        id: "T-RISK",
        assignee: "overloaded",
        remaining_work_days: 6,
        remaining_calendar_days: 4,
        task_load_bp: 1500
      }
    ]

    loads = %{
      "overloaded" => 9000,
      "near_cap" => 7500,
      "available" => 5500
    }

    res = DeadlineRiskForecaster.forecast(tasks, loads, trials: 100, seed: 77)
    assert res.status == :slip_risk_detected
    assert [suggestion] = res.reassignment_suggestions
    assert suggestion.to_assignee == "available"
    assert suggestion.target_load_after_bp == 7000
    assert suggestion.target_load_after_bp <= 8500
    assert suggestion.risk_after_bp <= suggestion.risk_before_bp
  end

  test "healthy portfolio yields :on_track with zero reassignments" do
    tasks = [
      %{
        id: "T-OK",
        assignee: "eng_1",
        remaining_work_days: 2,
        remaining_calendar_days: 10,
        task_load_bp: 1000
      }
    ]

    res = DeadlineRiskForecaster.forecast(tasks, %{"eng_1" => 3500}, trials: 100, seed: 11)
    assert res.status == :on_track
    assert res.at_risk_count == 0
    assert res.reassignment_suggestions == []
  end

  test "deterministic replay: identical seed yields byte-identical forecast" do
    tasks = [
      %{id: "T-1", assignee: "a", remaining_work_days: 5, remaining_calendar_days: 5, task_load_bp: 1200}
    ]

    loads = %{"a" => 8000, "b" => 4000}

    r1 = DeadlineRiskForecaster.forecast(tasks, loads, trials: 150, seed: 123_456)
    r2 = DeadlineRiskForecaster.forecast(tasks, loads, trials: 150, seed: 123_456)
    assert r1 == r2
  end
end
