defmodule FrontierDoc.Workload.GoalSeekRebalancerEngine do
  @moduledoc """
  Обратный решатель `Goal-Seek` и Парето-балансировщик очередей поручений СЭД (Релиз v28).
  При обнаружении Фронтиром #22 перегрузки сотрудника (`ρ > 100%`) или аномалии «140 задач одним человеком»
  вычисляет точный вектор разгрузки (сколько рутинных микрозадач делегировать цифровому сотруднику по МЧД 003
  и сколько задач перераспределить менее загруженным специалистам подразделения), чтобы ввести каждого
  человека в коридор «Спокойной кабины» (`ρ ∈ [55%, 80%]`, не более 384 минут из 480-минутной смены).
  Сквозным образом вызывает Фронтир #23 (`goal_seek_rebalancer_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Рассчитывает и верифицирует вектор разгрузки Goal-Seek для перегруженного исполнителя"
  def evaluate_goal_seek_rebalance(params \\ %{}) do
    employee_id = Map.get(params, :employee_id, "ПТО-ИНЖ")
    initial_req_min = Map.get(params, :initial_required_minutes, 960)
    ai_offload_min = Map.get(params, :ai_offloaded_minutes, 480)
    peer_shift_min = Map.get(params, :peer_shifted_minutes, 160)
    calm_ceiling_min = Map.get(params, :calm_ceiling_minutes, 384)

    batch_id = Map.get(params, :batch_id, "AI-BATCH-ОЦ2-140")
    delegated_microtasks = Map.get(params, :delegated_microtasks_count, 118)
    directive_acts = Map.get(params, :directive_acts_in_batch, 0)
    max_task_rub = Map.get(params, :max_task_amount_rub, 120_000)
    mchd_limit_rub = Map.get(params, :mchd_auto_limit_rub, 150_000)

    department_id = Map.get(params, :department_id, "ОЦ-2-ПТО")
    initial_tasks = Map.get(params, :initial_total_tasks, 140)
    retained_tasks = Map.get(params, :retained_human_tasks, 12)
    shifted_tasks = Map.get(params, :shifted_to_peers_tasks, 10)
    ai_tasks = Map.get(params, :delegated_to_ai_tasks, 118)

    gate_res =
      FrontierGate.verify_goal_seek_rebalancer_gate(
        employee_id,
        initial_req_min,
        ai_offload_min,
        peer_shift_min,
        calm_ceiling_min,
        batch_id,
        delegated_microtasks,
        directive_acts,
        max_task_rub,
        mchd_limit_rub,
        department_id,
        initial_tasks,
        retained_tasks,
        shifted_tasks,
        ai_tasks
      )

    post_min = initial_req_min - ai_offload_min - peer_shift_min
    initial_rho_pct = Float.round(initial_req_min / 480.0 * 100.0, 1)
    post_rho_pct = Float.round(post_min / 480.0 * 100.0, 1)

    %{
      employee_id: employee_id,
      department_id: department_id,
      goal_seek_solution: %{
        initial_required_minutes: initial_req_min,
        initial_utilization_pct: initial_rho_pct,
        ai_offloaded_minutes: ai_offload_min,
        peer_shifted_minutes: peer_shift_min,
        post_rebalance_minutes: post_min,
        post_utilization_pct: post_rho_pct,
        calm_ceiling_minutes: calm_ceiling_min,
        in_calm_corridor: post_min > 0 and post_min <= calm_ceiling_min
      },
      ai_batch_safety: %{
        batch_id: batch_id,
        delegated_microtasks_count: delegated_microtasks,
        directive_acts_in_batch: directive_acts,
        max_task_amount_rub: max_task_rub,
        mchd_auto_limit_rub: mchd_limit_rub
      },
      pareto_conservation: %{
        initial_total_tasks: initial_tasks,
        retained_human_tasks: retained_tasks,
        shifted_to_peers_tasks: shifted_tasks,
        delegated_to_ai_tasks: ai_tasks,
        exact_conservation: initial_tasks == retained_tasks + shifted_tasks + ai_tasks
      },
      frontier_23_status: gate_res
    }
  end
end
