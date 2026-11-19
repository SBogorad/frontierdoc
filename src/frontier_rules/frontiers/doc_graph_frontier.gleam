//// Фронтир семантической и ссылочной связности пакета документов (Document Graph Integrity / DAG).
//// Проверяет, что связанные документы (`CUI -> CIM -> IRS`) образуют ацикличный граф без
//// висячих ссылок, несовпадения коридоров и финансовых разрывов.

import frontier_rules/domain/railway_doc.{
  type RailwayDocument, CimConsignmentNote, CuiCapacityDirective,
  IrsSettlementSheet,
}
import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, type NormativeRef, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}

/// Связь между документами в корпоративном графе СЭД
pub type DocLink {
  DocLink(child_doc_id: String, parent_doc_id: String, link_kind: DocLinkKind)
}

/// Тип нормативной зависимости между документами
pub type DocLinkKind {
  /// Накладная CIM привязана к выделенной нитке графика CUI/UIC 406
  ConsignmentUnderCapacity
  /// Расчётная ведомость IRS 30301 закрывает перевозку по накладной CIM или приказу CUI
  SettlementForTransport
}

/// Проверяет, что дочерний документ ссылается на реально существующий и не заблокированный родительский документ
pub fn verify_parent_exists_and_approved(
  child_doc: RailwayDocument,
  parent_opt: Option(RailwayDocument),
  parent_is_broadcasted: Bool,
) -> Option(FrontierViolation) {
  case parent_opt, parent_is_broadcasted {
    None, _ ->
      Some(DocGraphViolation(
        detail: "parent_doc_id (missing for " <> child_doc.doc_id <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-DOC-GRAPH",
          clause: "Sec. 6.1 (Referential Integrity)",
          description: "Нарушена ссылочная целостность: родительский документ не найден в реестре СЭД",
        ),
      ))
    Some(parent), False ->
      Some(DocGraphViolation(
        detail: "parent_doc_id (" <> parent.doc_id <> " not broadcasted)",
        normative: NormativeRef(
          regulation_code: "MOREQ-DOC-GRAPH",
          clause: "Sec. 6.2 (Parent Status Precondition)",
          description: "Нельзя привязать дочерний документ к родителю, не прошедшему Фронтир рассылки",
        ),
      ))
    Some(_), True -> None
  }
}

/// Проверяет междакументную финансовую и предметную непротиворечивость (Cross-Document Consistency):
/// Сумма дочернего документа не может превышать лимит родительского документа в цепочке `CUI -> CIM -> IRS`
pub fn verify_parent_child_consistency(
  parent_doc: RailwayDocument,
  child_doc: RailwayDocument,
) -> List(FrontierViolation) {
  let amount_check = case
    child_doc.amount_sesterces > parent_doc.amount_sesterces
  {
    True ->
      Some(DocGraphViolation(
        detail: "child_amount ("
          <> int.to_string(child_doc.amount_sesterces)
          <> " > "
          <> int.to_string(parent_doc.amount_sesterces)
          <> ")",
        normative: NormativeRef(
          regulation_code: "UIC-IRS-30301-LINK",
          clause: "Clause 4.7 (Parent-Child Valuation Ceiling)",
          description: "Финансовая оценка дочернего документа превышает лимит родительского документа в связке",
        ),
      ))
    False -> None
  }

  let hierarchy_check = case parent_doc.payload, child_doc.payload {
    CuiCapacityDirective(_, _, _), CimConsignmentNote(_, _, _, _) -> None
    CuiCapacityDirective(_, _, _), IrsSettlementSheet(_, _) -> None
    CimConsignmentNote(_, _, _, _), IrsSettlementSheet(_, _) -> None
    _, _ ->
      Some(DocGraphViolation(
        detail: "payload_hierarchy ("
          <> parent_doc.doc_id
          <> " -> "
          <> child_doc.doc_id
          <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-DOC-GRAPH",
          clause: "Sec. 6.4 (Canonical Document Hierarchy CUI->CIM->IRS)",
          description: "Нарушена иерархия типов связных документов: допустима только цепочка Приказ нитки (CUI) -> Накладная (CIM) -> Ведомость (IRS)",
        ),
      ))
  }

  [amount_check, hierarchy_check]
  |> list.filter_map(fn(x) { option.to_result(x, Nil) })
}

/// Контроль кумулятивного освоения бюджета родительского документа (Non-Double-Spending):
/// Сумма всех ранее выпущенных дочерних документов плюс новый дочерний документ
/// не может превышать лимит родительского приказа или накладной.
pub fn verify_cumulative_children_budget(
  parent_doc: RailwayDocument,
  existing_children_total_sesterces: Int,
  new_child_doc: RailwayDocument,
) -> Option(FrontierViolation) {
  let new_total =
    existing_children_total_sesterces + new_child_doc.amount_sesterces
  case new_total > parent_doc.amount_sesterces {
    True ->
      Some(DocGraphViolation(
        detail: "cumulative_budget_exceeded ("
          <> int.to_string(new_total)
          <> " > "
          <> int.to_string(parent_doc.amount_sesterces)
          <> ")",
        normative: NormativeRef(
          regulation_code: "UIC-IRS-30301-CUMULATIVE",
          clause: "Clause 4.9 (Anti-Split & Cumulative Budget Ceiling)",
          description: "Кумулятивная сумма дочерних документов превышает лимит родительского акта (защита от дробления транзакций)",
        ),
      ))
    False -> None
  }
}
