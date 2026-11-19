//// Фронтир 23: Обратный математический решатель `Goal-Seek` для автоматической перебалансировки
//// очередей задач исполнителей в эргономический коридор «Спокойной кабины» (ρ ∈ [55%, 80%] по ГОСТ Р ИСО 11064),
//// безопасной пакетной делегации рутинных микрозадач цифровым сотрудникам (МЧД 003) и контроля закона сохранения поручений.
//// Проверяет 3 детерминированных инварианта:
//// 1) `GOALSEEK-CALM-CORRIDOR-CONVERGENCE`: После применения вектора разгрузки (передача части рутины ИИ-референту
////    `ai_offloaded_minutes` и перераспределение части задач коллегам `peer_shifted_minutes`) остаточная нагрузка
////    человека обязана войти в безопасный коридор «Спокойной кабины» (`post_rebalance_minutes <= calm_ceiling_minutes`,
////    где потолок спокойной работы составляет ≤ 80% фонда смены, т.е. ≤ 384 мин из 480 мин);
//// 2) `GOALSEEK-AI-BATCH-MCHD-SAFE`: В пакет микрозадач, передаваемых цифровому сотруднику при авторазгрузке,
////    категорически запрещено включать директивные акты исключительной компетенции человека (`directive_acts_in_batch == 0`),
////    а сумма каждой задачи не должна превышать рублёвый лимит МЧД 003 (`max_task_amount_rub <= mchd_auto_limit_rub`);
//// 3) `GOALSEEK-PARETO-CONSERVATION-LAW`: Закон сохранения поручений при Парето-перебалансировке подразделения —
////    сумма задач, оставшихся у сотрудника (`retained_human_tasks`), переданных коллегам (`shifted_to_peers_tasks`)
////    и агрегированных ИИ-референтом (`delegated_to_ai_tasks`), обязана строго равняться исходному пулу (`initial_total_tasks`),
////    ни одно поручение не может потеряться (`lost_or_dropped_tasks == 0`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка сходимости обратного решателя Goal-Seek в коридор «Спокойной кабины» ≤ 80% смены (GOALSEEK-CALM-CORRIDOR-CONVERGENCE)
pub fn verify_goal_seek_calm_corridor(
  employee_id: String,
  initial_required_minutes: Int,
  ai_offloaded_minutes: Int,
  peer_shifted_minutes: Int,
  calm_ceiling_minutes: Int,
) -> Option(FrontierViolation) {
  let post_rebalance_minutes =
    initial_required_minutes - ai_offloaded_minutes - peer_shifted_minutes

  let not_converged =
    initial_required_minutes <= 0
    || ai_offloaded_minutes < 0
    || peer_shifted_minutes < 0
    || calm_ceiling_minutes <= 0
    || calm_ceiling_minutes > 384
    || post_rebalance_minutes < 264
    || post_rebalance_minutes > calm_ceiling_minutes

  use <- bool.guard(
    when: not_converged,
    return: Some(DocGraphViolation(
      detail: "goal_seek_corridor_not_reached ("
        <> employee_id
        <> ": post_min="
        <> int.to_string(post_rebalance_minutes)
        <> ", calm_max="
        <> int.to_string(calm_ceiling_minutes)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GOALSEEK-CALM-CORRIDOR-CONVERGENCE",
        clause: "ГОСТ Р ИСО 11064-4 & Алгоритм обратного решателя Goal-Seek (Коридор «Спокойной кабины» ρ ≤ 80% / 384 мин)",
        description: "Вектор перебалансировки Goal-Seek отклонён: остаточная трудоёмкость задач сотрудника после разгрузки превышает порог «Спокойной кабины» (80% фонда смены)",
      ),
    )),
  )

  None
}

/// Проверка безопасности пакетной передачи рутинных микрозадач цифровому сотруднику по МЧД 003 (GOALSEEK-AI-BATCH-MCHD-SAFE)
pub fn verify_ai_batch_delegation_safety(
  batch_id: String,
  delegated_microtasks_count: Int,
  directive_acts_in_batch: Int,
  max_task_amount_rub: Int,
  mchd_auto_limit_rub: Int,
) -> Option(FrontierViolation) {
  let unsafe_ai_batch =
    delegated_microtasks_count < 1
    || directive_acts_in_batch > 0
    || max_task_amount_rub < 0
    || mchd_auto_limit_rub <= 0
    || max_task_amount_rub > mchd_auto_limit_rub

  use <- bool.guard(
    when: unsafe_ai_batch,
    return: Some(DocGraphViolation(
      detail: "unsafe_ai_batch_delegation ("
        <> batch_id
        <> ": directives="
        <> int.to_string(directive_acts_in_batch)
        <> ", max_rub="
        <> int.to_string(max_task_amount_rub)
        <> "/"
        <> int.to_string(mchd_auto_limit_rub)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GOALSEEK-AI-BATCH-MCHD-SAFE",
        clause: "NIST AI RMF 1.0 & Стандарт МЧД ФНС 003 (Запрет пакетной делегации директивных актов ИИ-референту)",
        description: "Заблокирована пакетная передача задач цифровому сотруднику при Goal-Seek разгрузке: в пакет попали директивные приказы, требующие личной УКЭП руководителя, либо превышен лимит МЧД 003",
      ),
    )),
  )

  None
}

/// Закон сохранения поручений при автоматической Парето-перебалансировке очереди подразделения (GOALSEEK-PARETO-CONSERVATION-LAW)
pub fn verify_pareto_task_conservation(
  department_id: String,
  initial_total_tasks: Int,
  retained_human_tasks: Int,
  shifted_to_peers_tasks: Int,
  delegated_to_ai_tasks: Int,
) -> Option(FrontierViolation) {
  let accounted_tasks =
    retained_human_tasks + shifted_to_peers_tasks + delegated_to_ai_tasks

  let conservation_broken =
    initial_total_tasks <= 0
    || retained_human_tasks < 0
    || shifted_to_peers_tasks < 0
    || delegated_to_ai_tasks < 0
    || initial_total_tasks != accounted_tasks

  use <- bool.guard(
    when: conservation_broken,
    return: Some(DocGraphViolation(
      detail: "pareto_task_conservation_violated ("
        <> department_id
        <> ": initial="
        <> int.to_string(initial_total_tasks)
        <> " != accounted="
        <> int.to_string(accounted_tasks)
        <> ")",
      normative: NormativeRef(
        regulation_code: "GOALSEEK-PARETO-CONSERVATION-LAW",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 4.20 & Инвариант сохранения потока поручений при ребалансировке",
        description: "Нарушен закон сохранения контрольных поручений при перебалансировке очереди: сумма распределённых задач не совпадает с исходным пулом (потеря или дублирование карточки)",
      ),
    )),
  )

  None
}
