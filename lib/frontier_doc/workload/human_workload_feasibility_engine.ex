defmodule FrontierDoc.Workload.HumanWorkloadFeasibilityEngine do
  @moduledoc """
  Математический движок контроля задач «В работе» (WIP), расчёта физической и когнитивной
  выполнимости пула поручений каждого сотрудника и детекции аномалии фиктивного закрытия
  («100 задач одним человеком» / некорректная декомпозиция процесса).
  Вызывает Фронтир #22 (`human_workload_feasibility_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Проверяет математическую возможность одновременного выполнения задач сотрудником и отсутствие фиктивного штампования"
  def evaluate_employee_workload(params \\ %{}) do
    employee_id = Map.get(params, :employee_id, "ИСП-ОЦ2-ИНЖЕНЕР-01")
    active_tasks = Map.get(params, :active_tasks_count, 6)
    total_req_min = Map.get(params, :total_required_minutes, 310)
    avail_window_min = Map.get(params, :available_window_minutes, 480)

    closed_in_shift = Map.get(params, :closed_tasks_in_shift, 14)
    min_cog_min = Map.get(params, :min_cognitive_minutes_per_task, 15)
    shift_window_min = Map.get(params, :shift_window_minutes, 480)

    concurrent_wip = Map.get(params, :concurrent_wip_tasks, 6)
    max_safe_wip = Map.get(params, :max_safe_wip_limit, 10)
    ctx_loss_pct = Map.get(params, :context_switch_loss_pct, 18)

    gate_res =
      FrontierGate.verify_human_workload_feasibility_gate(
        employee_id,
        active_tasks,
        total_req_min,
        avail_window_min,
        closed_in_shift,
        min_cog_min,
        shift_window_min,
        concurrent_wip,
        max_safe_wip,
        ctx_loss_pct
      )

    utilization_pct = Float.round(total_req_min / max(avail_window_min, 1) * 100.0, 1)
    avg_minutes_per_closed = Float.round(shift_window_min / max(closed_in_shift, 1), 1)

    diagnosis =
      cond do
        closed_in_shift * min_cog_min > shift_window_min and closed_in_shift >= 50 ->
          "АНОМАЛИЯ «100+ ЗАДАЧ»: Фиктивное закрытие («резиновый штамп») ИЛИ некорректная декомпозиция процесса на мусорные микрозадачи (факт #{avg_minutes_per_closed} мин/задача при минимуме #{min_cog_min} мин)"

        total_req_min > avail_window_min ->
          "ФИЗИЧЕСКАЯ ПЕРЕГРУЗКА (ρ = #{utilization_pct}% > 100%): Сотрудник физически не успеет выполнить пул задач без срыва SLA"

        concurrent_wip > max_safe_wip or ctx_loss_pct > 35 ->
          "КОГНИТИВНЫЙ ТРЭШИНГ (WIP = #{concurrent_wip} > #{max_safe_wip}): Потери на переключение контекста #{ctx_loss_pct}% разрушают фокус"

        true ->
          "МАТЕМАТИЧЕСКИ ВЫПОЛНИМО (ρ = #{utilization_pct}% ≤ 100%, среднее время #{avg_minutes_per_closed} мин ≥ #{min_cog_min} мин)"
      end

    %{
      employee_id: employee_id,
      capacity_balance: %{
        active_tasks_count: active_tasks,
        total_required_minutes: total_req_min,
        available_window_minutes: avail_window_min,
        utilization_pct: utilization_pct,
        mathematically_feasible: total_req_min <= avail_window_min
      },
      anti_rubber_stamp_audit: %{
        closed_tasks_in_shift: closed_in_shift,
        min_cognitive_minutes_per_task: min_cog_min,
        required_cognitive_budget_min: closed_in_shift * min_cog_min,
        shift_window_minutes: shift_window_min,
        avg_fact_minutes_per_task: avg_minutes_per_closed
      },
      wip_multitasking: %{
        concurrent_wip_tasks: concurrent_wip,
        max_safe_wip_limit: max_safe_wip,
        context_switch_loss_pct: ctx_loss_pct
      },
      diagnosis: diagnosis,
      frontier_22_status: gate_res
    }
  end
end
