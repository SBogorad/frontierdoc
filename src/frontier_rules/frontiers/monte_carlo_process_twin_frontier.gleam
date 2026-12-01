//// Фронтир 29: Синхронный цифровой двойник бизнес-процессов («Модель ДО / ПОСЛЕ нормативного документа»),
//// проактивный ИИ-опросник неясных параметров, поиск каскадного влияния на смежные процессы (Blast Radius)
//// и стохастическое моделирование методом Монте-Карло до подписания на масштабе миллионов процессов,
//// миллионов сотрудников и десятков миллионов цифровых ИИ-агентов (архитектор «Лаплас»).
//// Проверяет 4 детерминированных математических инварианта перед допуском документа к подписанию:
//// 1) `PROC-TWIN-BEFORE-AFTER-DELTA`: Смысловой проект документа обязан сопровождаться валидной парой
////    исполнимых моделей процесса «ДО» и «ПОСЛЕ» (`before_after_models_built == True`) при нуле неразрешённых
////    уточняющих вопросов процессного ИИ-агента (`unresolved_agent_questions == 0`);
//// 2) `PROC-BLAST-RADIUS-CLOSURE`: Полное сканирование транзитивного графа смежных процессов 1–3 круга
////    (`coupled_processes_scanned >= 1` и `unscanned_coupled_processes == 0`), на которые повлияет изменение;
//// 3) `MONTE-CARLO-P99-TAIL-RISK-GATE`: Проведение не менее 1 000 стохастических прогонов Монте-Карло (`monte_carlo_runs >= 1000`)
////    с проверкой того, что 99-й перцентиль времени цикла ПОСЛЕ изменения не пробивает SLA (`p99_post_cycle_minutes <= sla_limit_minutes`),
////    а вероятность каскадного срыва в пике нагрузки не превышает порога (`tail_overload_prob_permille <= max_allowed_prob_permille`);
//// 4) `SWARM-MILLION-AGENT-STABILITY-GATE`: Устойчивость роя на масштабе миллионов одновременных процессов,
////    миллионов людей и десятков миллионов цифровых сотрудников — коэффициент каскадного размножения меж-агентных
////    сообщений строго докритический (`swarm_amplification_x100 < 100`, т.е. R_0 < 1.00) при отсутствии дедлоков (`deadlock_cycles_detected == 0`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка построения модели процесса «ДО / ПОСЛЕ» и закрытия уточняющих вопросов ИИ-агента (PROC-TWIN-BEFORE-AFTER-DELTA)
pub fn verify_process_twin_before_after_delta(
  doc_id: String,
  before_after_models_built: Bool,
  unresolved_agent_questions: Int,
  process_nodes_mutated: Int,
) -> Option(FrontierViolation) {
  let twin_incomplete =
    !before_after_models_built
    || unresolved_agent_questions > 0
    || process_nodes_mutated < 1

  use <- bool.guard(
    when: twin_incomplete,
    return: Some(DocGraphViolation(
      detail: "process_twin_delta_incomplete ("
        <> doc_id
        <> ": unresolved_q="
        <> int.to_string(unresolved_agent_questions)
        <> ", mutated_nodes="
        <> int.to_string(process_nodes_mutated)
        <> ")",
      normative: NormativeRef(
        regulation_code: "PROC-TWIN-BEFORE-AFTER-DELTA",
        clause: "Стандарт синхронного моделирования процессов при составлении НПА разд. 1 (Модель ДО / ПОСЛЕ и ИИ-опросник)",
        description: "Подписание заблокировано: не завершено построение сравнительной модели процесса «ДО и ПОСЛЕ» документа либо остались неотвеченные уточняющие вопросы процессного ИИ-агента",
      ),
    )),
  )

  None
}

/// Контроль полноты анализа каскадного влияния на смежные бизнес-процессы (PROC-BLAST-RADIUS-CLOSURE)
pub fn verify_cross_process_blast_radius(
  doc_id: String,
  coupled_processes_scanned: Int,
  unscanned_coupled_processes: Int,
  cross_process_sla_conflicts: Int,
) -> Option(FrontierViolation) {
  let blast_radius_unsafe =
    coupled_processes_scanned < 1
    || unscanned_coupled_processes > 0
    || cross_process_sla_conflicts > 0

  use <- bool.guard(
    when: blast_radius_unsafe,
    return: Some(DocGraphViolation(
      detail: "cross_process_blast_radius_hazard ("
        <> doc_id
        <> ": scanned="
        <> int.to_string(coupled_processes_scanned)
        <> ", unscanned="
        <> int.to_string(unscanned_coupled_processes)
        <> ", conflicts="
        <> int.to_string(cross_process_sla_conflicts)
        <> ")",
      normative: NormativeRef(
        regulation_code: "PROC-BLAST-RADIUS-CLOSURE",
        clause: "Стандарт транзитивного анализа смежных процессов (Blast Radius Graph Closure Sec. 2.2)",
        description: "Обнаружена скрытая коллизия со смежными бизнес-процессами 1–3 круга либо граф каскадного влияния просканирован не полностью",
      ),
    )),
  )

  None
}

/// Предподписной гейт стохастического моделирования Монте-Карло и хвостового риска P99 (MONTE-CARLO-P99-TAIL-RISK-GATE)
pub fn verify_monte_carlo_p99_tail_risk(
  doc_id: String,
  monte_carlo_runs: Int,
  p99_post_cycle_minutes: Int,
  sla_limit_minutes: Int,
  tail_overload_prob_permille: Int,
  max_allowed_prob_permille: Int,
) -> Option(FrontierViolation) {
  let tail_risk_breached =
    monte_carlo_runs < 1000
    || p99_post_cycle_minutes <= 0
    || sla_limit_minutes <= 0
    || p99_post_cycle_minutes > sla_limit_minutes
    || tail_overload_prob_permille < 0
    || max_allowed_prob_permille < 0
    || tail_overload_prob_permille > max_allowed_prob_permille

  use <- bool.guard(
    when: tail_risk_breached,
    return: Some(DocGraphViolation(
      detail: "monte_carlo_p99_tail_risk_exceeded ("
        <> doc_id
        <> ": runs="
        <> int.to_string(monte_carlo_runs)
        <> ", p99="
        <> int.to_string(p99_post_cycle_minutes)
        <> "m > sla="
        <> int.to_string(sla_limit_minutes)
        <> "m, prob_permille="
        <> int.to_string(tail_overload_prob_permille)
        <> "/"
        <> int.to_string(max_allowed_prob_permille)
        <> ")",
      normative: NormativeRef(
        regulation_code: "MONTE-CARLO-P99-TAIL-RISK-GATE",
        clause: "Стандарт стохастической верификации Монте-Карло и квантиля P99 (Закон Кингмана G/G/m Sec. 3.1)",
        description: "Моделирование Монте-Карло выявило взрыв очередей в 99-м перцентиле (P99 превышает SLA) или недопустимую вероятность срыва при пиковой стохастической нагрузке до подписания документа",
      ),
    )),
  )

  None
}

/// Устойчивость роя на масштабе миллионов процессов, людей и десятков миллионов ИИ-агентов (SWARM-MILLION-AGENT-STABILITY-GATE)
pub fn verify_million_agent_swarm_stability(
  doc_id: String,
  concurrent_processes_count: Int,
  active_digital_agents_count: Int,
  swarm_amplification_x100: Int,
  deadlock_cycles_detected: Int,
) -> Option(FrontierViolation) {
  let swarm_unstable =
    concurrent_processes_count < 1
    || active_digital_agents_count < 1
    || swarm_amplification_x100 <= 0
    || swarm_amplification_x100 >= 100
    || deadlock_cycles_detected > 0

  use <- bool.guard(
    when: swarm_unstable,
    return: Some(DocGraphViolation(
      detail: "million_agent_swarm_instability ("
        <> doc_id
        <> ": procs="
        <> int.to_string(concurrent_processes_count)
        <> ", agents="
        <> int.to_string(active_digital_agents_count)
        <> ", R0_x100="
        <> int.to_string(swarm_amplification_x100)
        <> ", deadlocks="
        <> int.to_string(deadlock_cycles_detected)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SWARM-MILLION-AGENT-STABILITY-GATE",
        clause: "Стандарт устойчивости мультиагентного роя (1M+ сотрудников, 10M+ ИИ-агентов, Subcritical Branching R_0 < 1.0 Sec. 4.1)",
        description: "Заблокировано подписание документа: на масштабе миллионов параллельных процессов и цифровых сотрудников новое правило порождает каскадный шторм меж-агентных вызовов (R_0 >= 1.0) или взаимную блокировку (deadlock)",
      ),
    )),
  )

  None
}
