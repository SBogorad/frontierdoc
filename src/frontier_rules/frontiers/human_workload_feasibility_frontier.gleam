//// Фронтир 22: Математический контроль физической и когнитивной выполнимости задач в работе (WIP),
//// защита от перегрузки сотрудников и детектор аномалии фиктивного закрытия («100 задач одним человеком»)
//// по теории массового обслуживания (закон Литтла L = λW), эргономическому стандарту ГОСТ Р ИСО 11064
//// и закону деградации многозадачности Вайнберга.
//// Проверяет 3 детерминированных математических инварианта:
//// 1) `WORKLOAD-CAPACITY-FEASIBILITY`: Суммарная нормативная трудоёмкость всех одновременно назначенных
////    на сотрудника задач «В работе» (`total_required_minutes = Σ τ_i`) не может превышать доступный фонд
////    рабочего времени до дедлайна (`available_window_minutes`, например 480 мин в смену, ρ = Σ τ_i / T_avail <= 100%);
//// 2) `WORKLOAD-RUBBER-STAMP-ANOMALY`: Если один человек закрывает `closed_tasks_in_shift` задач (например, 100–200 задач)
////    быстрее физиологического минимума осмысленной проверки (`closed_tasks_in_shift * min_cognitive_minutes_per_task > shift_window_minutes`),
////    блокируется закрытие и выносится математический диагноз: либо фиктивное штампование («резиновый штамп» из-за перегрузки),
////    либо дефектная нарезка бизнес-процесса на мусорные микрозадачи;
//// 3) `WORKLOAD-CONTEXT-SWITCH-THRASHING`: Ограничение числа одновременно открытых параллельных процессов
////    у одного исполнителя (`concurrent_wip_tasks <= max_safe_wip_limit`, порог рабочей памяти ≤ 12 задач)
////    и потерь на переключение контекста (`context_switch_loss_pct <= 35%`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка математической возможности одновременного выполнения пула задач сотрудником (WORKLOAD-CAPACITY-FEASIBILITY)
pub fn verify_concurrent_workload_feasibility(
  employee_id: String,
  active_tasks_count: Int,
  total_required_minutes: Int,
  available_window_minutes: Int,
) -> Option(FrontierViolation) {
  let physically_impossible =
    active_tasks_count < 0
    || total_required_minutes < 0
    || available_window_minutes <= 0
    || total_required_minutes > available_window_minutes

  use <- bool.guard(
    when: physically_impossible,
    return: Some(DocGraphViolation(
      detail: "human_workload_capacity_exceeded ("
        <> employee_id
        <> ": tasks="
        <> int.to_string(active_tasks_count)
        <> ", req_min="
        <> int.to_string(total_required_minutes)
        <> " > avail_min="
        <> int.to_string(available_window_minutes)
        <> ")",
      normative: NormativeRef(
        regulation_code: "WORKLOAD-CAPACITY-FEASIBILITY",
        clause: "ГОСТ Р ИСО 11064-4 & Эргономический баланс загрузки (ρ = Στ_i / T_avail ≤ 1.0)",
        description: "Математически невозможно выполнить назначенный пул задач одновременно в установленный срок: суммарная трудоёмкость превышает физический фонд рабочего времени исполнителя",
      ),
    )),
  )

  None
}

/// Детектор аномалии «100 задач одним человеком»: защита от фиктивного штампования и дефектных микрозадач (WORKLOAD-RUBBER-STAMP-ANOMALY)
pub fn verify_anti_rubber_stamping_rate(
  employee_id: String,
  closed_tasks_in_shift: Int,
  min_cognitive_minutes_per_task: Int,
  shift_window_minutes: Int,
) -> Option(FrontierViolation) {
  let required_cognitive_budget =
    closed_tasks_in_shift * min_cognitive_minutes_per_task

  let rubber_stamp_detected =
    closed_tasks_in_shift <= 0
    || min_cognitive_minutes_per_task < 3
    || shift_window_minutes <= 0
    || required_cognitive_budget > shift_window_minutes

  use <- bool.guard(
    when: rubber_stamp_detected,
    return: Some(DocGraphViolation(
      detail: "rubber_stamp_or_defective_tasks_anomaly ("
        <> employee_id
        <> ": closed="
        <> int.to_string(closed_tasks_in_shift)
        <> " tasks, min_tau="
        <> int.to_string(min_cognitive_minutes_per_task)
        <> "m, needed="
        <> int.to_string(required_cognitive_budget)
        <> "m > shift="
        <> int.to_string(shift_window_minutes)
        <> "m)",
      normative: NormativeRef(
        regulation_code: "WORKLOAD-RUBBER-STAMP-ANOMALY",
        clause: "ГОСТ Р ИСО 11064 & Закон Хика — Хаймана (Нижний когнитивный порог осмысленной верификации τ_min)",
        description: "Аномалия пропускной способности (закрытие сотен задач одним человеком): физическое время на 1 задачу ниже порога чтения — зафиксировано либо формальное штампование без проверки из-за перегрузки, либо некорректная декомпозиция процесса на ручной спам",
      ),
    )),
  )

  None
}

/// Контроль предела параллельных задач в работе (WIP) и потерь на переключение контекста по закону Литтла (WORKLOAD-CONTEXT-SWITCH-THRASHING)
pub fn verify_cognitive_wip_saturation(
  employee_id: String,
  concurrent_wip_tasks: Int,
  max_safe_wip_limit: Int,
  context_switch_loss_pct: Int,
) -> Option(FrontierViolation) {
  let wip_thrashing =
    concurrent_wip_tasks < 0
    || max_safe_wip_limit < 1
    || max_safe_wip_limit > 15
    || concurrent_wip_tasks > max_safe_wip_limit
    || context_switch_loss_pct > 35

  use <- bool.guard(
    when: wip_thrashing,
    return: Some(DocGraphViolation(
      detail: "cognitive_wip_thrashing ("
        <> employee_id
        <> ": wip="
        <> int.to_string(concurrent_wip_tasks)
        <> "/"
        <> int.to_string(max_safe_wip_limit)
        <> ", ctx_loss="
        <> int.to_string(context_switch_loss_pct)
        <> "%)",
      normative: NormativeRef(
        regulation_code: "WORKLOAD-CONTEXT-SWITCH-THRASHING",
        clause: "Закон Литтла (L = λW) & Модель потерь переключения контекста Вайнберга (WIP ≤ 12, потери ≤ 35%)",
        description: "Превышен предел одновременно открытых задач «В работе» (WIP) на одного человека: деградация внимания от переключения контекста превышает 35%, требуется постановка в FIFO-очередь или передача рутины ИИ-референту",
      ),
    )),
  )

  None
}
