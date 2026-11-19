//// Фронтир семантической непротиворечивости условий договоров (Semantic Clause Conflict Detection)
//// и идемпотентной дедупликации повторных отправок документов (MoReq2010 M03 & ISO 15489-1 Sec. 9.3).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}

/// Проверяет семантическую совместимость параметров дополнительного соглашения с генеральным рамочным договором:
/// 1) Валютный/тарифный коридор (`corridor_code`) дочернего акта обязан совпадать с рамочным договором;
/// 2) Ставка штрафа/пени (`penalty_rate_bps`, в базисных пунктах) не может превышать потолок рамочного соглашения (`max_penalty_bps`).
pub fn verify_contract_clause_consistency(
  master_corridor: String,
  child_corridor: String,
  master_max_penalty_bps: Int,
  child_penalty_bps: Int,
) -> Option(FrontierViolation) {
  let corridor_mismatch = master_corridor != child_corridor
  let penalty_exceeded =
    child_penalty_bps > master_max_penalty_bps || child_penalty_bps < 0

  case corridor_mismatch || penalty_exceeded {
    True ->
      Some(DocGraphViolation(
        detail: "semantic_clause_conflict ("
          <> child_corridor
          <> ", bps="
          <> int.to_string(child_penalty_bps)
          <> ")",
        normative: NormativeRef(
          regulation_code: "MOREQ-SEMANTIC-CONFLICT",
          clause: "M03.5 (Cross-Clause Semantic Consistency)",
          description: "Обнаружено семантическое противоречие реквизитов дочернего акта условиям генерального соглашения (коридор или предельная ставка пени)",
        ),
      ))
    False -> None
  }
}

/// Проверяет идемпотентность регистрации: блокирует дублирующую отправку документа,
/// если канонический отпечаток `canonical_fingerprint` уже зарегистрирован в реестре активных дел.
pub fn verify_idempotent_deduplication(
  candidate_fingerprint: String,
  existing_fingerprints: List(String),
) -> Option(FrontierViolation) {
  case list.contains(existing_fingerprints, candidate_fingerprint) {
    True ->
      Some(DocGraphViolation(
        detail: "duplicate_document_fingerprint",
        normative: NormativeRef(
          regulation_code: "ISO15489-IDEMPOTENT-DEDUP",
          clause: "Sec. 9.3 (Record Registration Uniqueness & Deduplication)",
          description: "Отклонена дублирующая регистрация: документ с идентичным каноническим слепком содержимого уже проведён в СЭД",
        ),
      ))
    False -> None
  }
}
