//// Фронтир юридического удержания (Legal Hold) и защиты архивных дел от преждевременного уничтожения
//// (MoReq2010 M09 Disposal Holds & ISO 15489-1 Sec. 9.9 Disposition).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/option.{type Option, None, Some}

/// Проверяет, не наложен ли на электронное дело судебный или комплаенс-запрет на модификацию/отзыв (Legal Hold)
pub fn verify_not_under_legal_hold(
  doc_id: String,
  legal_hold_active: Bool,
  requested_action: String,
) -> Option(FrontierViolation) {
  case legal_hold_active {
    True ->
      Some(DocGraphViolation(
        detail: "legal_hold_freeze ("
          <> doc_id
          <> ":"
          <> requested_action
          <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-LEGAL-HOLD-FREEZE",
          clause: "M09.2 (Preservation & Litigation Hold Freeze)",
          description: "Операция заблокирована: на электронное дело наложен режим юридического удержания (Legal Hold), любые изменения и отзывы запрещены",
        ),
      ))
    False -> None
  }
}

/// Проверяет право на архивное списание/уничтожение дела (Disposition) по истечении нормативного срока хранения
pub fn verify_retention_disposition_eligibility(
  doc_id: String,
  created_year: Int,
  retention_years: Int,
  current_year: Int,
  legal_hold_active: Bool,
) -> Option(FrontierViolation) {
  case legal_hold_active {
    True ->
      Some(DocGraphViolation(
        detail: "disposition_blocked_by_hold (" <> doc_id <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-LEGAL-HOLD-FREEZE",
          clause: "M09.2 (Preservation & Litigation Hold Freeze)",
          description: "Невозможно списать архивное дело: активно юридическое удержание (Legal Hold)",
        ),
      ))
    False -> {
      let unlock_year = created_year + retention_years
      case current_year < unlock_year {
        True ->
          Some(DocGraphViolation(
            detail: "retention_unexpired ("
              <> int.to_string(current_year)
              <> " < "
              <> int.to_string(unlock_year)
              <> ")",
            normative: NormativeRef(
              regulation_code: "ISO15489-DISPOSITION-LOCK",
              clause: "Sec. 9.9 (Premature Destruction Prohibition)",
              description: "Запрещено уничтожение или архивное списание документа до истечения нормативного срока хранения по ISO 15489",
            ),
          ))
        False -> None
      }
    }
  }
}
