//// Фронтир 14: Кинематическая и М2М-безопасность национального парка автономных самоходных вагонов
//// (документ 15: «Склад Amazon на рельсах», ERTMS/ETCS Level 3 Virtual Coupling и Parallel Systems Platooning).
//// Проверяет 3 строгих физических и расчётных инварианта перед выдачей М2М-ордера CUI/CIM/IRS:
//// 1) `CONVOY-TAIL-JOIN-KINEMATICS`: Безопасность примыкания в хвост на ходу (Dynamic Tail-Join):
////    рассогласование скоростей `abs(convoy_speed_kmh - joining_speed_kmh) <= 2 км/ч` и зазор `gap_meters >= min_safe_gap_meters`;
//// 2) `CONVOY-PEEL-OFF-SWITCH-CLEARANCE`: Гарантия освобождения стрелочной горловины при высокоскоростной отцепке
////    (`time_to_clear_switch_sec + safety_margin_sec <= following_convoy_headway_sec`);
//// 3) `CONVOY-AERO-SLIPSTREAM-CLEARING`: Справедливый М2М-клиринг за движение в аэродинамической тени
////    (бонус ведущему вагону конвоя `slipstream_bonus_pct` строго в диапазоне `1..60%` от сэкономленной энергии).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверка безопасности динамического примыкания вагона в хвост конвоя с полосы разгона (CONVOY-TAIL-JOIN-KINEMATICS)
pub fn verify_dynamic_tail_join_kinematics(
  convoy_speed_kmh: Int,
  joining_car_speed_kmh: Int,
  gap_meters: Int,
  min_safe_gap_meters: Int,
) -> Option(FrontierViolation) {
  let speed_delta = case convoy_speed_kmh >= joining_car_speed_kmh {
    True -> convoy_speed_kmh - joining_car_speed_kmh
    False -> joining_car_speed_kmh - convoy_speed_kmh
  }

  let unsafe_join =
    convoy_speed_kmh <= 0
    || speed_delta > 2
    || gap_meters < min_safe_gap_meters
    || min_safe_gap_meters < 2

  use <- bool.guard(
    when: unsafe_join,
    return: Some(DocGraphViolation(
      detail: "unsafe_tail_join_kinematics (delta_kmh="
        <> int.to_string(speed_delta)
        <> ", gap_m="
        <> int.to_string(gap_meters)
        <> ", min_gap_m="
        <> int.to_string(min_safe_gap_meters)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CONVOY-TAIL-JOIN-KINEMATICS",
        clause: "ERTMS/ETCS Level 3 Virtual Coupling Sec. 5.1 (Dynamic Tail-Join)",
        description: "Отклонено динамическое примыкание вагона на ходу: рассогласование скоростей превышает 2 км/ч или тормозной зазор меньше безопасного",
      ),
    )),
  )

  None
}

/// Проверка освобождения стрелочного перевода при высокоскоростной отцепке на полосу торможения (CONVOY-PEEL-OFF-SWITCH-CLEARANCE)
pub fn verify_tail_peel_off_switch_clearance(
  time_to_clear_switch_sec: Int,
  safety_margin_sec: Int,
  following_convoy_headway_sec: Int,
) -> Option(FrontierViolation) {
  let collision_hazard =
    time_to_clear_switch_sec <= 0
    || safety_margin_sec < 5
    || time_to_clear_switch_sec + safety_margin_sec
    > following_convoy_headway_sec

  use <- bool.guard(
    when: collision_hazard,
    return: Some(DocGraphViolation(
      detail: "peel_off_switch_conflict (clear_s="
        <> int.to_string(time_to_clear_switch_sec)
        <> ", margin_s="
        <> int.to_string(safety_margin_sec)
        <> ", headway_s="
        <> int.to_string(following_convoy_headway_sec)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CONVOY-PEEL-OFF-SWITCH-CLEARANCE",
        clause: "ERTMS Virtual Coupling Sec. 5.4 (High-Speed Tail Peel-Off Clearance)",
        description: "Запрещена отцепка вагона на полосу торможения: время освобождения стрелочной горловины с запасом превышает интервал попутного конвоя",
      ),
    )),
  )

  None
}

/// Проверка М2М-клиринга за экономию энергии в аэродинамической тени конвоя (CONVOY-AERO-SLIPSTREAM-CLEARING)
pub fn verify_aerodynamic_slipstream_clearing(
  energy_saved_kwh: Int,
  slipstream_bonus_pct: Int,
) -> Option(FrontierViolation) {
  let invalid_clearing =
    energy_saved_kwh <= 0
    || slipstream_bonus_pct < 1
    || slipstream_bonus_pct > 60

  use <- bool.guard(
    when: invalid_clearing,
    return: Some(DocGraphViolation(
      detail: "invalid_slipstream_clearing (saved_kwh="
        <> int.to_string(energy_saved_kwh)
        <> ", bonus_pct="
        <> int.to_string(slipstream_bonus_pct)
        <> "%)",
      normative: NormativeRef(
        regulation_code: "CONVOY-AERO-SLIPSTREAM-CLEARING",
        clause: "UIC IRS 30301 M2M Platooning Addendum Sec. 7.2 (Aerodynamic Draft Clearing)",
        description: "Некорректный расчёт М2М-компенсации головному вагону за аэродинамическую тень (допустимый коридор 1..60% при положительной экономии кВт·ч)",
      ),
    )),
  )

  None
}
