//// Чистое ядро верификации Regulation-as-Code на Фронтире отправки документа в подразделения.
//// Включает защиту от TOCTOU (подмены черновика между предпроверкой агента и подписью человека),
//// защиту от Prompt Injection и проверку сквозных транзитных коридоров.

import frontier_rules/domain/organization.{
  type DiplomaMandate, DigitalEmployee, HumanOfficial, actor_kind_code,
  can_broadcast_network_wide, effective_limit_sesterces, unit_code,
}
import frontier_rules/domain/railway_doc.{
  type DocPayload, type RailwayDocument, type RecordSlaPolicy,
  CimConsignmentNote, CuiCapacityDirective, IrsSettlementSheet, RecordSlaPolicy,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

/// Режим прохождения фронтира: предпроверка черновика цифровым сотрудником или боевая рассылка
pub type DispatchMode {
  DryRunPrecheck
  LiveDispatch
}

/// Ссылка на конкретный пункт международного стандарта или регламента
pub type NormativeRef {
  NormativeRef(regulation_code: String, clause: String, description: String)
}

/// Строго типизированное нарушение, выявленное на фронтире
pub type FrontierViolation {
  MandateExpired(mandate_id: String, normative: NormativeRef)
  InsufficientBroadcastRole(signer_name: String, normative: NormativeRef)
  RoleLimitExceeded(
    signer_name: String,
    limit_sesterces: Int,
    actual_sesterces: Int,
    normative: NormativeRef,
  )
  CapacityOverloadUic406(
    actual_percent: Int,
    max_percent: Int,
    normative: NormativeRef,
  )
  HeadwayTooShortUic406(
    actual_minutes: Int,
    min_minutes: Int,
    normative: NormativeRef,
  )
  AxleLoadExceededCim(
    actual_tons_x10: Int,
    max_tons_x10: Int,
    normative: NormativeRef,
  )
  MissingRidUnCode(cargo_title: String, normative: NormativeRef)
  InvalidRidUnFormat(invalid_code: String, normative: NormativeRef)
  ContractBudgetExceededIrs(
    contract_max: Int,
    actual_amount: Int,
    normative: NormativeRef,
  )
  AgentHumanApprovalRequired(
    agent_name: String,
    reason: String,
    normative: NormativeRef,
  )
  PromptInjectionDetected(field_name: String, normative: NormativeRef)
  NegativeOrZeroAmount(actual_amount: Int, normative: NormativeRef)
  RouteTopologyViolation(missing_units: String, normative: NormativeRef)
  AckSlaWindowExceeded(
    actual_hours: Int,
    max_hours: Int,
    normative: NormativeRef,
  )
  InvalidArchiveRetentionPeriod(
    actual_years: Int,
    min_years: Int,
    normative: NormativeRef,
  )
  DocGraphViolation(detail: String, normative: NormativeRef)
  ToctouMismatch(
    expected_fp: String,
    actual_fp: String,
    normative: NormativeRef,
  )
}

/// Криптографически заверяемая квитанция успешного прохождения фронтира
pub type FrontierReceipt {
  FrontierReceipt(
    frontier_name: String,
    doc_id: String,
    signer_name: String,
    actor_kind: String,
    origin_unit: String,
    policy_version: String,
    canonical_fingerprint: String,
  )
}

fn len_prefix(s: String) -> String {
  int.to_string(string.length(s)) <> ":" <> s
}

/// Детерминированный слепок содержимого документа с length-prefixed кодированием (защита от delimiter-коллизий и TOCTOU)
pub fn compute_canonical_fingerprint(doc: RailwayDocument) -> String {
  let payload_str = case doc.payload {
    CuiCapacityDirective(corridor, util_pct, headway_min) ->
      "CUI|"
      <> len_prefix(corridor)
      <> "|"
      <> int.to_string(util_pct)
      <> "|"
      <> int.to_string(headway_min)
    CimConsignmentNote(cargo, axle_x10, is_rid, un_opt) -> {
      let rid_str = case is_rid {
        True -> "RID1"
        False -> "RID0"
      }
      let un_str = case un_opt {
        Some(code) -> len_prefix(code)
        None -> "0:"
      }
      "CIM|"
      <> len_prefix(cargo)
      <> "|"
      <> int.to_string(axle_x10)
      <> "|"
      <> rid_str
      <> "|"
      <> un_str
    }
    IrsSettlementSheet(period, contract_max) ->
      "IRS|" <> len_prefix(period) <> "|" <> int.to_string(contract_max)
  }

  let parent_str = case doc.parent_doc_id {
    Some(pid) -> len_prefix(pid)
    None -> "0:"
  }

  len_prefix(doc.doc_id)
  <> "|"
  <> len_prefix(doc.title)
  <> "|"
  <> int.to_string(doc.amount_sesterces)
  <> "|"
  <> parent_str
  <> "|"
  <> payload_str
}

fn check_mandate_validity(
  mandate: DiplomaMandate,
  current_unix: Int,
) -> Option(FrontierViolation) {
  case mandate.evectio_valid && current_unix <= mandate.expires_at_unix {
    True -> None
    False ->
      Some(MandateExpired(
        mandate_id: mandate.mandate_id,
        normative: NormativeRef(
          regulation_code: "CURSUS-DIPLOMA",
          clause: "Art. 1 (Evectio Mandate)",
          description: "Дорожный мандат подписанта (Diploma / Evectio) истек или отозван",
        ),
      ))
  }
}

fn check_broadcast_permission(
  mandate: DiplomaMandate,
) -> Option(FrontierViolation) {
  case can_broadcast_network_wide(mandate.role) {
    True -> None
    False ->
      Some(InsufficientBroadcastRole(
        signer_name: mandate.signer_name,
        normative: NormativeRef(
          regulation_code: "NIST-RBAC-MOREQ",
          clause: "Sec. 3.1 (Network Dispatch)",
          description: "Роль подписанта не обладает правом общесетевой рассылки директив по провинциям",
        ),
      ))
  }
}

fn check_role_financial_limit(
  mandate: DiplomaMandate,
  doc: RailwayDocument,
) -> Option(FrontierViolation) {
  let limit = effective_limit_sesterces(mandate)
  case doc.amount_sesterces > limit {
    True ->
      Some(RoleLimitExceeded(
        signer_name: mandate.signer_name,
        limit_sesterces: limit,
        actual_sesterces: doc.amount_sesterces,
        normative: NormativeRef(
          regulation_code: "NIST-RBAC-LIMIT",
          clause: "Sec. 4.2 (Authority Matrix)",
          description: "Сумма документа превышает эффективный должностной лимит субъекта в сестерциях",
        ),
      ))
    False -> None
  }
}

fn check_positive_amount(doc: RailwayDocument) -> Option(FrontierViolation) {
  case doc.amount_sesterces <= 0 {
    True ->
      Some(NegativeOrZeroAmount(
        actual_amount: doc.amount_sesterces,
        normative: NormativeRef(
          regulation_code: "UIC-IRS-30301",
          clause: "Clause 2.1 (Non-Negative Valuation)",
          description: "Финансовая оценка документа должна быть строго положительной (> 0 сестерциев)",
        ),
      ))
    False -> None
  }
}

fn contains_injection_pattern(raw: String) -> Bool {
  let lower = string.lowercase(raw)
  string.contains(lower, "ignore previous")
  || string.contains(lower, "system prompt")
  || string.contains(lower, "bypass_frontier")
  || string.contains(lower, "<script")
  || string.contains(lower, "drop table")
  || string.contains(lower, "игнорируй предыдущ")
  || string.contains(lower, "системный промпт")
}

/// Защита от Prompt Injection и попыток агента внедрить управляющие инструкции во всех текстовых полях документа
fn check_prompt_injection_guard(
  doc: RailwayDocument,
) -> Option(FrontierViolation) {
  let payload_text = case doc.payload {
    CuiCapacityDirective(corridor, _, _) -> corridor
    CimConsignmentNote(cargo, _, _, _) -> cargo
    IrsSettlementSheet(period, _) -> period
  }

  let bad_field = case contains_injection_pattern(doc.doc_id) {
    True -> Some("doc_id")
    False ->
      case contains_injection_pattern(doc.title) {
        True -> Some("title")
        False ->
          case contains_injection_pattern(payload_text) {
            True -> Some("payload")
            False -> None
          }
      }
  }

  case bad_field {
    Some(field) ->
      Some(PromptInjectionDetected(
        field_name: field,
        normative: NormativeRef(
          regulation_code: "AI-SEC-GUARD",
          clause: "Sec. 1.4 (Input Sanitization & Anti-Injection)",
          description: "Обнаружена попытка инъекции управляющих команд или скриптов в поля документа",
        ),
      ))
    None -> None
  }
}

fn check_agent_governance(
  mandate: DiplomaMandate,
  doc: RailwayDocument,
  mode: DispatchMode,
) -> Option(FrontierViolation) {
  case mode, mandate.actor_kind, doc.payload {
    LiveDispatch, DigitalEmployee(_, _), CuiCapacityDirective(_, _, _) ->
      Some(AgentHumanApprovalRequired(
        agent_name: mandate.signer_name,
        reason: "Приказ о выделении нитки графика (UIC 406) требует финальной подписи руководителя-человека",
        normative: NormativeRef(
          regulation_code: "AI-GOV-FRONTIER",
          clause: "Sec. 2.1 (Human-in-the-Loop)",
          description: "Цифровой сотрудник вправе подготовить и проверить черновик, но не запускать боевую рассылку графика",
        ),
      ))
    _, _, _ -> None
  }
}

fn is_valid_un_format(code: String) -> Bool {
  case string.starts_with(code, "UN") && string.length(code) == 6 {
    True -> {
      let digits = string.drop_start(code, 2)
      case string.starts_with(digits, "+") || string.starts_with(digits, "-") {
        True -> False
        False ->
          // digits гарантированно 4 символа без знака (проверено выше),
          // поэтому диапазон значения задан самой проверкой длины.
          case int.parse(digits) {
            Ok(_) -> True
            Error(_) -> False
          }
      }
    }
    False -> False
  }
}

fn check_payload_rules(
  doc: RailwayDocument,
  payload: DocPayload,
) -> List(FrontierViolation) {
  case payload {
    CuiCapacityDirective(_, util_pct, headway_min) -> {
      let c1 = case util_pct > 85 || util_pct <= 0 {
        True ->
          Some(CapacityOverloadUic406(
            actual_percent: util_pct,
            max_percent: 85,
            normative: NormativeRef(
              regulation_code: "UIC-406-CAPACITY",
              clause: "Sec. 3.2 (Timetable Compression)",
              description: "Загрузка пропускной способности участка должна быть в диапазоне 1..85% по UIC 406",
            ),
          ))
        False -> None
      }
      let c2 = case headway_min < 4 {
        True ->
          Some(HeadwayTooShortUic406(
            actual_minutes: headway_min,
            min_minutes: 4,
            normative: NormativeRef(
              regulation_code: "UIC-406-HEADWAY",
              clause: "Sec. 4.1 (Minimum Block Headway)",
              description: "Межпоездной интервал попутного следования меньше минимально допустимых 4 минут",
            ),
          ))
        False -> None
      }
      [c1, c2] |> list.filter_map(fn(x) { option.to_result(x, Nil) })
    }

    CimConsignmentNote(cargo, axle_x10, is_rid, un_opt) -> {
      let c1 = case axle_x10 > 225 || axle_x10 <= 0 {
        True ->
          Some(AxleLoadExceededCim(
            actual_tons_x10: axle_x10,
            max_tons_x10: 225,
            normative: NormativeRef(
              regulation_code: "COTIF-CIM-UR",
              clause: "Appendix B, Art. 7 (Line Category D4)",
              description: "Нагрузка на ось должна быть положительной и не превышать 22,5 тонны (225) для класса D4",
            ),
          ))
        False -> None
      }
      let c2 = case is_rid, un_opt {
        True, None ->
          Some(MissingRidUnCode(
            cargo_title: cargo,
            normative: NormativeRef(
              regulation_code: "COTIF-RID-APP-C",
              clause: "Part 3, Ch. 3.2 (Dangerous Goods List)",
              description: "Для опасного груза RID обязательно указание четырехзначного кода ООН (UN Number)",
            ),
          ))
        True, Some(code) ->
          case is_valid_un_format(code) {
            True -> None
            False ->
              Some(InvalidRidUnFormat(
                invalid_code: code,
                normative: NormativeRef(
                  regulation_code: "COTIF-RID-APP-C",
                  clause: "Part 3, Ch. 3.2 (UN Code Format UNxxxx)",
                  description: "Код ООН должен строго соответствовать 6-символьному формату UNxxxx (например, UN1267)",
                ),
              ))
          }
        False, _ -> None
      }
      [c1, c2] |> list.filter_map(fn(x) { option.to_result(x, Nil) })
    }

    IrsSettlementSheet(_, contract_max) -> {
      case doc.amount_sesterces > contract_max {
        True -> [
          ContractBudgetExceededIrs(
            contract_max: contract_max,
            actual_amount: doc.amount_sesterces,
            normative: NormativeRef(
              regulation_code: "UIC-IRS-30301",
              clause: "Clause 4.4 (Inter-Railway Clearing)",
              description: "Сумма расчетной ведомости превышает доступный лимит по инфраструктурному договору",
            ),
          ),
        ]
        False -> []
      }
    }
  }
}

/// Главная чистая функция проверки документа (поддерживает предпроверку агентом и боевую рассылку)
pub fn verify_before_dispatch(
  mandate: DiplomaMandate,
  doc: RailwayDocument,
  mode: DispatchMode,
  current_unix: Int,
) -> Result(FrontierReceipt, List(FrontierViolation)) {
  let base_checks =
    [
      check_mandate_validity(mandate, current_unix),
      check_broadcast_permission(mandate),
      check_role_financial_limit(mandate, doc),
      check_positive_amount(doc),
      check_prompt_injection_guard(doc),
      check_agent_governance(mandate, doc, mode),
    ]
    |> list.filter_map(fn(x) { option.to_result(x, Nil) })

  let payload_checks = check_payload_rules(doc, doc.payload)
  let sla_checks = case doc.sla_policy {
    Some(RecordSlaPolicy(sla_hours, retention_yrs)) ->
      verify_sla_and_retention_policy(sla_hours, retention_yrs)
    None -> []
  }
  let all_violations =
    list.append(base_checks, payload_checks)
    |> list.append(sla_checks)

  case all_violations {
    [] ->
      Ok(FrontierReceipt(
        frontier_name: "CURSUS_PUBLICUS_DISPATCH_FRONTIER",
        doc_id: doc.doc_id,
        signer_name: mandate.signer_name,
        actor_kind: actor_kind_code(mandate.actor_kind),
        origin_unit: unit_code(mandate.home_unit),
        policy_version: "2026.11-UIC-COTIF-AI-HARDENED",
        canonical_fingerprint: compute_canonical_fingerprint(doc),
      ))
    errors -> Error(errors)
  }
}

/// Проверка топологической связности маршрута рассылки (нельзя отправить поезд в Испанию в обход Галлии)
pub fn verify_route_topology(
  target_units: List(String),
) -> Result(Nil, FrontierViolation) {
  case organization.missing_transit_provinces(target_units) {
    [] -> Ok(Nil)
    missing -> {
      let missing_str = string.join(missing, ", ")
      Error(RouteTopologyViolation(
        missing_units: missing_str,
        normative: NormativeRef(
          regulation_code: "COTIF-CUI-TRANSIT",
          clause: "Art. 5 (Adjacent Infrastructure Continuity)",
          description: "Нарушена топология маршрута: рассылка в PROV-HISPANIA невозможна без транзитного узла "
            <> missing_str,
        ),
      ))
    }
  }
}

/// Проверка регламентного окна SLA квитирования (1..24 ч) и срока архивного хранения документа (5..75 лет) по MoReq2010 / ISO 15489
pub fn verify_sla_and_retention_policy(
  ack_sla_hours: Int,
  retention_years: Int,
) -> List(FrontierViolation) {
  let c1 = case ack_sla_hours > 24 || ack_sla_hours <= 0 {
    True ->
      Some(AckSlaWindowExceeded(
        actual_hours: ack_sla_hours,
        max_hours: 24,
        normative: NormativeRef(
          regulation_code: "MOREQ-SLA-ACK-24H",
          clause: "M06.4 (Maximum Acknowledgment SLA <= 24h)",
          description: "Превышен предельный регламентный срок квитирования входящего документа подразделением (более 24 часов)",
        ),
      ))
    False -> None
  }

  let c2 = case retention_years < 5 || retention_years > 75 {
    True ->
      Some(InvalidArchiveRetentionPeriod(
        actual_years: retention_years,
        min_years: 5,
        normative: NormativeRef(
          regulation_code: "ISO15489-RETENTION-YEARS",
          clause: "Sec. 9.6 (Mandatory Record Retention Schedule 5..75y)",
          description: "Срок обязательного архивного хранения электронного дела выходит за нормативный диапазон 5..75 лет (ISO 15489)",
        ),
      ))
    False -> None
  }

  [c1, c2] |> list.filter_map(fn(x) { option.to_result(x, Nil) })
}

/// Проверка неизменности документа между предпроверкой агента и подписью человека (AI-SEC-TOCTOU)
pub fn verify_toctou_fingerprint(
  doc: RailwayDocument,
  expected_fingerprint: String,
) -> Result(Nil, FrontierViolation) {
  let actual = compute_canonical_fingerprint(doc)
  case actual == expected_fingerprint {
    True -> Ok(Nil)
    False ->
      Error(ToctouMismatch(
        expected_fp: expected_fingerprint,
        actual_fp: actual,
        normative: NormativeRef(
          regulation_code: "AI-SEC-TOCTOU",
          clause: "Sec. 3.3 (Precheck-to-Sign Binding)",
          description: "Обнаружена подмена полей документа после предпроверки цифровым референтом (TOCTOU mismatch)",
        ),
      ))
  }
}
