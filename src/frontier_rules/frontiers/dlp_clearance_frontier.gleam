//// Фронтир мандатного управления доступом (MAC Bell-LaPadula) и защиты от утечек данных (DLP)
//// в контуре цифровых сотрудников СЭД (NIST SP 800-162 & AI Data Leakage Prevention).

import frontier_rules/domain/organization.{
  type ActorKind, type OfficialRole, ConsulImperator, DigitalEmployee,
  HumanOfficial, LegatusProPraetore, PraefectusAegypti, PraefectusVehiculorum,
  Proconsul,
}
import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/option.{type Option, None, Some}
import gleam/string

/// Гриф конфиденциальности электронного документа в СЭД
pub type SecurityClassification {
  PublicOpen
  InternalUse
  ConfidentialCommercial
  ImperialSecret
}

fn classification_rank(c: SecurityClassification) -> Int {
  case c {
    PublicOpen -> 1
    InternalUse -> 2
    ConfidentialCommercial -> 3
    ImperialSecret -> 4
  }
}

fn role_max_clearance_rank(role: OfficialRole, kind: ActorKind) -> Int {
  let base_rank = case role {
    ConsulImperator -> 4
    PraefectusVehiculorum -> 4
    PraefectusAegypti -> 3
    Proconsul -> 3
    LegatusProPraetore -> 2
  }
  case kind {
    HumanOfficial -> base_rank
    // Цифровые сотрудники (ИИ-агенты) никогда не имеют допуска к грифу ImperialSecret (ранг <= 3)
    DigitalEmployee(_, _) ->
      case base_rank > 3 {
        True -> 3
        False -> base_rank
      }
  }
}

/// Проверяет соответствие уровня допуска субъекта грифу секретности документа (NIST-MAC-CLEARANCE)
pub fn verify_security_clearance(
  role: OfficialRole,
  kind: ActorKind,
  doc_classification: SecurityClassification,
) -> Option(FrontierViolation) {
  let required = classification_rank(doc_classification)
  let actual = role_max_clearance_rank(role, kind)

  case actual < required {
    True ->
      Some(DocGraphViolation(
        detail: "insufficient_mac_clearance",
        normative: NormativeRef(
          regulation_code: "NIST-MAC-CLEARANCE",
          clause: "Bell-LaPadula Sec. 3.2 (Mandatory Access Control)",
          description: "Уровень мандатного допуска роли или ИИ-агента недостаточен для работы с грифом секретности документа",
        ),
      ))
    False -> None
  }
}

/// DLP-фильтр: блокирует отправку документа во внешние подразделения, если в заголовке или тексте
/// остались нецензурированные маркеры криптоключей, персональных данных или закрытых токенов (AI-DLP-REDACTION)
pub fn verify_dlp_no_sensitive_leaks(
  title: String,
  payload_summary: String,
) -> Option(FrontierViolation) {
  let combined = string.lowercase(title <> " " <> payload_summary)
  let has_leak =
    string.contains(combined, "private_key")
    || string.contains(combined, "secret_token")
    || string.contains(combined, "паспортные данные")
    || string.contains(combined, "ключ эцп")

  case has_leak {
    True ->
      Some(DocGraphViolation(
        detail: "dlp_sensitive_marker_detected",
        normative: NormativeRef(
          regulation_code: "AI-DLP-REDACTION",
          clause: "Sec. 2.8 (Zero Sensitive Data Exfiltration)",
          description: "DLP-шлюз заблокировал документ: обнаружены нецензурированные маркеры ключей ЭЦП, токенов или персональных данных",
        ),
      ))
    False -> None
  }
}
