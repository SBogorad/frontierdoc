//// Фронтир 13: Исполнимые бизнес-процессы BPMN 2.0 на акторах BEAM и экономическая оценка жизненного цикла ИТ-систем
//// (по материалам доклада А. Блинова «Исполнимые бизнес-процессы и BPMS» и акторной модели Erlang/Elixir).
//// Проверяет 3 строгих инварианта:
//// 1) `BPMN2-GATEWAY-DETERMINISM`: Отсутствие тупиков (deadlocks) и непокрытых тайм-аутов в шлюзах BPMN 2.0 (`XOR` / `Event-Based`);
//// 2) `ECON-ANNUITY-PV-HORIZON`: Учёт конечного срока службы системы `t` по формуле аннуитета (Слайд 8: PV = C/k - C/(k*(1+k)^t))
////    и ограничение погрешности бессрочной ренты;
//// 3) `ECON-TRANSFERRED-EFFECT-SHIELD`: Защита «перенесённого экономического эффекта» (резерв непрерывности и киберустойчивости
////    не ниже стоимости возврата процесса из цифровой среды в физическую).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка детерминированности шлюза исполняемой модели BPMN 2.0 (BPMN2-GATEWAY-DETERMINISM):
/// У каждого шлюза (`ExclusiveGateway` / `EventBasedGateway`), исполняемого актором BEAM (`:gen_statem`),
/// должна быть минимум 1 активная исходящая ветка (`active_outgoing_branches >= 1`) и 0 непокрытых тайм-аутов (`unhandled_timeout_paths == 0`).
pub fn verify_bpmn_gateway_determinism(
  gateway_id: String,
  active_outgoing_branches: Int,
  unhandled_timeout_paths: Int,
) -> Option(FrontierViolation) {
  let deadlock_or_leak =
    active_outgoing_branches < 1 || unhandled_timeout_paths > 0

  use <- bool.guard(
    when: deadlock_or_leak,
    return: Some(DocGraphViolation(
      detail: "bpmn2_gateway_deadlock ("
        <> gateway_id
        <> ": branches="
        <> int.to_string(active_outgoing_branches)
        <> ", unhandled_timeouts="
        <> int.to_string(unhandled_timeout_paths)
        <> ")",
      normative: NormativeRef(
        regulation_code: "BPMN2-GATEWAY-DETERMINISM",
        clause: "OMG BPMN 2.0.2 Sec. 13.2 & BEAM Actor State Machine Determinism",
        description: "Шлюз бизнес-процесса BPMN 2.0 содержит тупик (0 активных веток) или непокрытый тайм-аут ожидания события в акторе BEAM",
      ),
    )),
  )

  None
}

/// Проверка горизонта жизненного цикла ИТ-системы и погрешности бессрочной ренты к аннуитету (ECON-ANNUITY-PV-HORIZON):
/// Срок эксплуатации системы `lifecycle_years_t` обязан быть задан (`>= 1` года), а доля погрешности бессрочной ренты
/// `perpetuity_error_pct = 100 / (1 + k)^t` не должна превышать допустимый порог искажения `max_allowed_error_pct`.
pub fn verify_annuity_lifecycle_horizon(
  lifecycle_years_t: Int,
  perpetuity_error_pct: Int,
  max_allowed_error_pct: Int,
) -> Option(FrontierViolation) {
  let invalid_horizon =
    lifecycle_years_t < 1 || perpetuity_error_pct > max_allowed_error_pct

  use <- bool.guard(
    when: invalid_horizon,
    return: Some(DocGraphViolation(
      detail: "annuity_horizon_distortion (t="
        <> int.to_string(lifecycle_years_t)
        <> "y, error_pct="
        <> int.to_string(perpetuity_error_pct)
        <> "%, max="
        <> int.to_string(max_allowed_error_pct)
        <> "%)",
      normative: NormativeRef(
        regulation_code: "ECON-ANNUITY-PV-HORIZON",
        clause: "Методика оценки ЦТ (Слайд 8): Аннуитет PV = C/k - C/(k*(1+k)^t)",
        description: "Не задан срок жизненного цикла информационной системы t или погрешность формулы бессрочной ренты превышает допустимый порог",
      ),
    )),
  )

  None
}

/// Контроль защиты «перенесённого экономического эффекта» (ECON-TRANSFERRED-EFFECT-SHIELD):
/// При переносе бизнес-процесса из физической среды в виртуальную защита непрерывности (`cyber_fallback_reserve_hs`)
/// обязана полностью покрывать перенесённый экономический эффект (`transferred_effect_hs`), чтобы исключить катастрофические
/// затраты на возврат процесса в ручной режим при кибератаке или выводе системы из эксплуатации.
pub fn verify_transferred_economic_effect_shield(
  transferred_effect_hs: Int,
  cyber_fallback_reserve_hs: Int,
) -> Option(FrontierViolation) {
  let unshielded =
    transferred_effect_hs <= 0
    || cyber_fallback_reserve_hs < transferred_effect_hs

  use <- bool.guard(
    when: unshielded,
    return: Some(DocGraphViolation(
      detail: "transferred_effect_unshielded (transferred="
        <> int.to_string(transferred_effect_hs)
        <> ", reserve="
        <> int.to_string(cyber_fallback_reserve_hs)
        <> ")",
      normative: NormativeRef(
        regulation_code: "ECON-TRANSFERRED-EFFECT-SHIELD",
        clause: "Концепция автоматизации БП (Раздел «Перенесённый экономический эффект»)",
        description: "Недостаточное покрытие перенесённого экономического эффекта резервом киберустойчивости и автономного восстановления",
      ),
    )),
  )

  None
}
