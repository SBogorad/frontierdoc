//// Фронтир 30: Обратный стохастический синтезатор контрпредложений (Counterfactual Process Patch Synthesizer)
//// и 30-суточный Time-Travel симулятор затухания каскадных волн нагрузки (Архитектор «Лаплас» & Куратор-Верификатор «Эгида»).
//// Когда предподписной симулятор Монте-Карло (Фронтир №29) блокирует проект документа из-за взрыва
//// хвостового квантиля времени цикла (P99 > SLA) или сверхкритического шторма роя ИИ-агентов (R_0 >= 1.0),
//// Фронтир №30 решает обратную стохастическую задачу и проверяет 4 детерминированных инварианта контр-патча:
//// 1) `CPS-INVERSE-P99-CONVERGENCE`: Обратный синтез параметров процесса (шардирование очереди k >= 2,
////    пакетное окно агрегации событий) обязан строго снизить P99 с аварийного значения до уровня внутри SLA
////    (`p99_patched_minutes < p99_raw_minutes` и `p99_patched_minutes <= sla_limit_minutes`);
//// 2) `CPS-SWARM-R0-DAMPING-PATCH`: Контрпредложение для мультиагентного роя обязано включать идемпотентную
////    дедупликацию (`idempotent_dedup_enabled == True`) и гасить коэффициент размножения вызовов в безопасный
////    докритический коридор (`patched_r0_x100 <= 85 < 100`);
//// 3) `CPS-MINIMAL-AST-DIFF-GUARD`: Синтезированный патч модифицирует только целевые блоки управленческого
////    решения (`1 <= mutated_ast_blocks_count <= max_allowed_ast_blocks`), не затрагивает неизменяемую шапку
////    автошаблона (`header_blocks_touched == 0`) и не вносит ручных стилей (`manual_style_tags_injected == 0`);
//// 4) `CPS-TIME-TRAVEL-WAVE-30D-STABILITY`: Прогноз распространения волн нагрузки на горизонте не менее 30 суток
////    (`horizon_days >= 30`) по связанным узлам (`NODE-NORTH-90100`, `NODE-WEST-90200`, `Департамент Д-01`)
////    гарантирует пиковую загрузку очередей `peak_wave_utilization_pct <= 85` и полное затухание остаточных
////    волн к 30-м суткам (`residual_backlog_waves_day30 == 0`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка сходимости обратного стохастического контр-патча по квантилю P99 (CPS-INVERSE-P99-CONVERGENCE)
pub fn verify_counterfactual_p99_convergence(
  doc_id: String,
  synthesized_patches_count: Int,
  p99_raw_minutes: Int,
  p99_patched_minutes: Int,
  sla_limit_minutes: Int,
) -> Option(FrontierViolation) {
  let convergence_failed =
    synthesized_patches_count < 1
    || p99_raw_minutes <= 0
    || p99_patched_minutes <= 0
    || sla_limit_minutes <= 0
    || p99_patched_minutes >= p99_raw_minutes
    || p99_patched_minutes > sla_limit_minutes

  use <- bool.guard(
    when: convergence_failed,
    return: Some(DocGraphViolation(
      detail: "counterfactual_p99_convergence_failed ("
        <> doc_id
        <> ": patches="
        <> int.to_string(synthesized_patches_count)
        <> ", p99_raw="
        <> int.to_string(p99_raw_minutes)
        <> "m -> p99_patched="
        <> int.to_string(p99_patched_minutes)
        <> "m, sla="
        <> int.to_string(sla_limit_minutes)
        <> "m)",
      normative: NormativeRef(
        regulation_code: "CPS-INVERSE-P99-CONVERGENCE",
        clause: "Стандарт обратного стохастического синтеза контрпредложений разд. 1 (Inverse Kingman P99 Solver)",
        description: "Синтезированный контр-патч процесса не устраняет пробой 99-го перцентиля времени цикла (P99 после патча превышает SLA либо не даёт строгого снижения очереди)",
      ),
    )),
  )

  None
}

/// Проверка гашения лавинообразного шторма роя ИИ-агентов в контрпредложении (CPS-SWARM-R0-DAMPING-PATCH)
pub fn verify_counterfactual_swarm_r0_damping(
  doc_id: String,
  raw_r0_x100: Int,
  patched_r0_x100: Int,
  idempotent_dedup_enabled: Bool,
) -> Option(FrontierViolation) {
  let damping_failed =
    raw_r0_x100 <= 0
    || patched_r0_x100 <= 0
    || patched_r0_x100 >= raw_r0_x100
    || patched_r0_x100 > 85
    || !idempotent_dedup_enabled

  use <- bool.guard(
    when: damping_failed,
    return: Some(DocGraphViolation(
      detail: "counterfactual_swarm_r0_damping_failed ("
        <> doc_id
        <> ": raw_R0_x100="
        <> int.to_string(raw_r0_x100)
        <> " -> patched_R0_x100="
        <> int.to_string(patched_r0_x100)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CPS-SWARM-R0-DAMPING-PATCH",
        clause: "Стандарт демпфирования мультиагентного роя разд. 2 (Subcritical Branching Damping R_0 <= 0.85)",
        description: "Контр-патч не гасит коэффициент размножения меж-агентных вызовов до безопасного докритического порога R_0 <= 0.85 либо не включает идемпотентный фильтр дедупликации",
      ),
    )),
  )

  None
}

/// Контроль минимальности правок семантического AST и неприкосновенности шапки автошаблона (CPS-MINIMAL-AST-DIFF-GUARD)
pub fn verify_minimal_semantic_ast_mutation(
  doc_id: String,
  mutated_ast_blocks_count: Int,
  max_allowed_ast_blocks: Int,
  header_blocks_touched: Int,
  manual_style_tags_injected: Int,
) -> Option(FrontierViolation) {
  let ast_diff_invalid =
    mutated_ast_blocks_count < 1
    || max_allowed_ast_blocks < 1
    || mutated_ast_blocks_count > max_allowed_ast_blocks
    || header_blocks_touched > 0
    || manual_style_tags_injected > 0

  use <- bool.guard(
    when: ast_diff_invalid,
    return: Some(DocGraphViolation(
      detail: "minimal_semantic_ast_mutation_breach ("
        <> doc_id
        <> ": mutated_blocks="
        <> int.to_string(mutated_ast_blocks_count)
        <> "/"
        <> int.to_string(max_allowed_ast_blocks)
        <> ", header_touched="
        <> int.to_string(header_blocks_touched)
        <> ", style_tags="
        <> int.to_string(manual_style_tags_injected)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CPS-MINIMAL-AST-DIFF-GUARD",
        clause: "Стандарт минимальной семантической правки AST без разрушения автошаблона разд. 3",
        description: "Автоматическое контрпредложение затрагивает неизменяемые реквизиты шапки автошаблона, вносит ручные теги форматирования или превышает допустимый объём точечной правки блока решения",
      ),
    )),
  )

  None
}

/// Проверка устойчивости 30-суточного прогноза распространения каскадных волн нагрузки (CPS-TIME-TRAVEL-WAVE-30D-STABILITY)
pub fn verify_time_travel_wave_30d_stability(
  doc_id: String,
  horizon_days: Int,
  peak_wave_utilization_pct: Int,
  residual_backlog_waves_day30: Int,
) -> Option(FrontierViolation) {
  let wave_unstable =
    horizon_days < 30
    || peak_wave_utilization_pct <= 0
    || peak_wave_utilization_pct > 85
    || residual_backlog_waves_day30 > 0

  use <- bool.guard(
    when: wave_unstable,
    return: Some(DocGraphViolation(
      detail: "time_travel_wave_30d_instability ("
        <> doc_id
        <> ": horizon_days="
        <> int.to_string(horizon_days)
        <> ", peak_rho="
        <> int.to_string(peak_wave_utilization_pct)
        <> "%, day30_backlog_waves="
        <> int.to_string(residual_backlog_waves_day30)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CPS-TIME-TRAVEL-WAVE-30D-STABILITY",
        clause: "Стандарт 30-суточного Time-Travel моделирования каскадных волн нагрузки разд. 4",
        description: "При моделировании распространения волн нагрузки на 30 суток вперёд обнаружен вторичный перегруз смежных узлов (пиковая загрузка > 85%) или незатухающий хвост очереди к 30-му дню",
      ),
    )),
  )

  None
}
