//// Фронтир #25: Управление функциональными флагами СЭД (Feature Flags),
//// защита неотключаемых базовых инвариантов, матрица замещения руководителей (И.О. по МЧД 003)
//// и контроль пересечения интервалов отпусков с доступностью заместителя (`V1–V3` ТЗ f3.md).
//// Основание: Типовой регламент СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489) (пп. 5.2, 5.38–5.39),
//// Приказ ФНС России от 19.09.2023 № ЕД-7-26/648@ (МЧД 003), NIST RBAC и NIST AI RMF 1.0.

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

pub type AdminFeatureGovernanceAudit {
  AdminFeatureGovernanceAudit(
    toggle_id: String,
    core_mandatory_frontiers_disabled: Int,
    has_admin_signature: Bool,
    toggled_by_ai: Bool,
    audit_reason_chars: Int,
    substitution_active: Bool,
    principal_clearance_rank: Int,
    deputy_clearance_rank: Int,
    has_delegation_mchd: Bool,
    principal_same_as_deputy: Bool,
  )
}

/// 1. Запрет отключения конституционного ядра безопасности СЭД (ADMIN-CORE-FRONTIER-NONBYPASS)
pub fn verify_core_frontier_nonbypass(
  toggle_id: String,
  core_mandatory_frontiers_disabled: Int,
) -> Option(FrontierViolation) {
  let core_disabled_violation = core_mandatory_frontiers_disabled > 0
  use <- bool.guard(when: !core_disabled_violation, return: None)

  Some(DocGraphViolation(
    "Попытка отключить базовый конституционный инвариант СЭД ("
      <> toggle_id
      <> ", отключено базовых модулей: "
      <> int.to_string(core_mandatory_frontiers_disabled)
      <> "): УКЭП ГОСТ Р 34.10-2012, МЧД 003, Merkle-журнал :disk_log и запрет ИИ-автоподписи ОРД неотключаемы",
    NormativeRef(
      regulation_code: "ADMIN-CORE-FRONTIER-NONBYPASS",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.38 / ФЗ № 63-ФЗ",
      description: "Конституционные защитные фронтиры криптографии и журналирования СЭД являются неотключаемыми",
    ),
  ))
}

/// 2. Запрет самовольного переключения флагов ИИ-агентом и контроль подписи администратора (ADMIN-FEATURE-TOGGLE-DUAL-AUTH)
pub fn verify_feature_toggle_dual_auth(
  toggle_id: String,
  toggled_by_ai: Bool,
  has_admin_signature: Bool,
  audit_reason_chars: Int,
) -> Option(FrontierViolation) {
  let unauthorized_toggle =
    toggled_by_ai || !has_admin_signature || audit_reason_chars < 8
  use <- bool.guard(when: !unauthorized_toggle, return: None)

  Some(DocGraphViolation(
    "Переключение функционального флага ("
      <> toggle_id
      <> ") заблокировано: запрещено самовольное переключение ИИ-агентом, обязательна УКЭП администратора и основание в журнале аудита (>= 8 символов)",
    NormativeRef(
      regulation_code: "ADMIN-FEATURE-TOGGLE-DUAL-AUTH",
      clause: "NIST RBAC / NIST AI RMF 1.0 Govern 1.2",
      description: "Двухфакторная авторизация переключения Feature Flags администратором безопасности с записью основания в аудит-лог",
    ),
  ))
}

/// 3. Контроль матрицы временного замещения руководителей И.О. по МЧД 003 (ADMIN-SUBSTITUTION-MCHD-CONTINUITY)
pub fn verify_substitution_mchd_continuity(
  toggle_id: String,
  substitution_active: Bool,
  has_delegation_mchd: Bool,
  principal_clearance_rank: Int,
  deputy_clearance_rank: Int,
  principal_same_as_deputy: Bool,
) -> Option(FrontierViolation) {
  let invalid_substitution =
    substitution_active
    && {
      !has_delegation_mchd
      || deputy_clearance_rank < principal_clearance_rank
      || principal_same_as_deputy
    }
  use <- bool.guard(when: !invalid_substitution, return: None)

  Some(DocGraphViolation(
    "Нарушение матрицы временного замещения руководителя ("
      <> toggle_id
      <> "): требуется действующая передоверенная МЧД 003, ранг допуска И.О. не ниже основного подписанта и запрет самозамещения",
    NormativeRef(
      regulation_code: "ADMIN-SUBSTITUTION-MCHD-CONTINUITY",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.39 / Приказ ФНС № ЕД-7-26/648@ (МЧД 003)",
      description: "Непрерывность полномочий и соответствие ранга допуска при временном замещении руководителя (И.О.)",
    ),
  ))
}

/// 4. Контроль непересечения интервалов отпусков и доступности назначенного заместителя V1-V3 (ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY)
pub fn verify_vacation_overlap_and_deputy_availability(
  employee_id: String,
  req_start_day: Int,
  req_end_day: Int,
  existing_start_day: Int,
  existing_end_day: Int,
  deputy_on_vacation: Bool,
  has_deputy_assigned: Bool,
) -> Option(FrontierViolation) {
  let intervals_overlap =
    req_start_day <= existing_end_day && existing_start_day <= req_end_day
  let invalid_vacation =
    req_start_day > req_end_day
    || intervals_overlap
    || deputy_on_vacation
    || !has_deputy_assigned
  use <- bool.guard(when: !invalid_vacation, return: None)

  Some(DocGraphViolation(
    "Конфликт графика отпусков или замещения ("
      <> employee_id
      <> ": ["
      <> int.to_string(req_start_day)
      <> ".."
      <> int.to_string(req_end_day)
      <> "] vs ["
      <> int.to_string(existing_start_day)
      <> ".."
      <> int.to_string(existing_end_day)
      <> "]): обнаружено наложение периодов отпуска, некорректный интервал дат либо отсутствие доступного И.О.",
    NormativeRef(
      regulation_code: "ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY",
      clause: "ТК РФ ст. 123 / Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.39 (Модуль Отпуска и Замещения V1-V5)",
      description: "Запрет регистрации пересекающихся периодов отпуска одного сотрудника или назначения И.О., находящегося в отпуске в тот же период",
    ),
  ))
}

/// Сводная проверка структуры аудита Админ-панели СЭД
pub fn verify_admin_feature_governance(
  audit: AdminFeatureGovernanceAudit,
) -> List(FrontierViolation) {
  let v1 =
    verify_core_frontier_nonbypass(
      audit.toggle_id,
      audit.core_mandatory_frontiers_disabled,
    )
  let v2 =
    verify_feature_toggle_dual_auth(
      audit.toggle_id,
      audit.toggled_by_ai,
      audit.has_admin_signature,
      audit.audit_reason_chars,
    )
  let v3 =
    verify_substitution_mchd_continuity(
      audit.toggle_id,
      audit.substitution_active,
      audit.has_delegation_mchd,
      audit.principal_clearance_rank,
      audit.deputy_clearance_rank,
      audit.principal_same_as_deputy,
    )

  collect_some([v1, v2, v3])
}

fn collect_some(
  items: List(Option(FrontierViolation)),
) -> List(FrontierViolation) {
  case items {
    [] -> []
    [Some(v), ..rest] -> [v, ..collect_some(rest)]
    [None, ..rest] -> collect_some(rest)
  }
}
