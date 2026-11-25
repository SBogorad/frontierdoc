defmodule FrontierDoc.WorkloadBalancerTest do
  use ExUnit.Case, async: true

  alias FrontierDoc.WorkloadBalancer, as: Balancer

  @team [
    %{
      employee_id: "emp_1",
      role: "engineer",
      skills: ["routing", "audit"],
      growth_skills: ["simulation"],
      daily_capacity_min: 480,
      assigned_min: 120,
      focus_window_active: true,
      max_load_ratio: 0.85
    },
    %{
      employee_id: "emp_2",
      role: "engineer",
      skills: ["simulation", "docs"],
      growth_skills: ["routing"],
      daily_capacity_min: 480,
      assigned_min: 180,
      focus_window_active: false,
      max_load_ratio: 0.85
    }
  ]

  test "WB-01: safe_cap_min строго соблюдает потолок 85% смены (408 мин из 480)" do
    assert Balancer.safe_cap_min(%{daily_capacity_min: 480, max_load_ratio: 0.85}) == 408
    assert Balancer.safe_cap_min(%{daily_capacity_min: 360, max_load_ratio: 0.85}) == 306
  end

  test "WB-02 и WB-03: balance_queue снимает рутину, не допускает перегрузки > 85% и сохраняет сумму минут" do
    tasks = [
      %{task_id: "T-1", duration_min: 90, category: "core", impact: 5, required_skills: ["routing"]},
      %{task_id: "T-2", duration_min: 60, category: "core", impact: 4, required_skills: ["simulation"]},
      %{task_id: "T-R", duration_min: 45, category: "routine", impact: 1, urgent: false}
    ]

    res = Balancer.balance_queue(@team, tasks)

    assert length(res.routine_offload) == 1
    assert res.metrics.saved_routine_min == 45
    assert length(res.assignments) == 2
    assert res.unassigned == []
    assert res.metrics.conservation_ok == true
    assert res.metrics.overloaded_count_after == 0

    for p <- res.profiles_after do
      assert p.assigned_min <= Balancer.safe_cap_min(p)
    end
  end

  test "WB-02 (дефицит ёмкости): задачи сверх безопасного потолка уходят в unassigned, а не перегружают людей" do
    saturated_team = [
      %{employee_id: "emp_a", daily_capacity_min: 480, assigned_min: 390, max_load_ratio: 0.85}
    ]

    tasks = [
      %{task_id: "T-BIG", duration_min: 60, category: "core", impact: 9}
    ]

    res = Balancer.balance_queue(saturated_team, tasks)

    assert res.assignments == []
    assert length(res.unassigned) == 1
    assert hd(res.profiles_after).assigned_min == 390
    assert res.metrics.overloaded_count_after == 0
  end

  test "WB-06 (отсутствие вечных очередей): стареющая задача обгоняет свежую высокоприоритетную" do
    old_low = %{task_id: "T-OLD", duration_min: 60, category: "core", impact: 1, wait_ticks: 21}
    fresh_high = %{task_id: "T-NEW", duration_min: 60, category: "core", impact: 10, wait_ticks: 0}

    assert Balancer.effective_priority(old_low) > Balancer.effective_priority(fresh_high)

    # Только 1 слот в смене — должна пройти именно T-OLD (защита от starvation)
    one_slot_team = [
      %{employee_id: "emp_1", daily_capacity_min: 480, assigned_min: 348, max_load_ratio: 0.85}
    ]

    res = Balancer.balance_queue(one_slot_team, [fresh_high, old_low])
    assert [%{task_id: "T-OLD"}] = res.assignments
    assert [%{task_id: "T-NEW"}] = res.unassigned
  end

  test "WB-03, WB-05, WB-07: rebalance_team снимает перегрузку и перекос > 1.35x с сохранением общей нагрузки" do
    skewed_team = [
      %{employee_id: "emp_hot", daily_capacity_min: 480, assigned_min: 450, max_load_ratio: 0.85},
      %{employee_id: "emp_mid", daily_capacity_min: 480, assigned_min: 240, max_load_ratio: 0.85},
      %{employee_id: "emp_free", daily_capacity_min: 480, assigned_min: 120, max_load_ratio: 0.85}
    ]

    tasks_by_emp = %{
      "emp_hot" => [
        %{task_id: "H-1", duration_min: 60},
        %{task_id: "H-2", duration_min: 60},
        %{task_id: "H-3", duration_min: 90}
      ],
      "emp_mid" => [%{task_id: "M-1", duration_min: 60}],
      "emp_free" => []
    }

    res = Balancer.rebalance_team(skewed_team, tasks_by_emp)

    assert res.fairness_before.status == :rebalance_required
    assert res.fairness_after.status == :ok
    assert res.fairness_after.overloaded_ids == []
    assert res.fairness_after.skewed_ids == []
    assert res.metrics.conservation_ok == true
    assert res.metrics.total_assigned_min_before == res.metrics.total_assigned_min_after
    assert res.metrics.steps_used >= 1
  end

  test "Защита окна фокуса: несрочная рутина не попадает в назначения сотрудника с focus_window_active" do
    tasks = [
      %{task_id: "R-1", duration_min: 20, category: "routine", urgent: false},
      %{task_id: "R-2", duration_min: 30, category: "routine", urgent: true}
    ]

    res = Balancer.balance_queue(@team, tasks)
    assert length(res.routine_offload) == 1
    assert [%{task_id: "R-2"}] = res.assignments
  end
end
