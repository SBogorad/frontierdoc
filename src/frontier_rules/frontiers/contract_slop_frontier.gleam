//// Фронтир защиты от «нейрослопа» (AI Slop / Low-Signal Hallucination Guard)
//// и строгой валидации контрактной схемы документа (TypeSpec / Schemathesis Shift-Left Governance).
//// Основано на практиках борьбы с деградацией качества ИИ-генерации (интервью Н. Соболева #98).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/string

/// Блокирует «нейрослоп» (AI Slop) — бюрократическую воду, незаполненные шаблоны (`[TBD]`, `TODO`, `Lorem ipsum`,
/// `As an AI`) и вырожденные описания короче 12 символов (AI-ANTISLOP-SIGNAL).
pub fn verify_no_ai_slop_or_boilerplate(
  title: String,
  payload_summary: String,
) -> Option(FrontierViolation) {
  let combined = string.lowercase(title <> " " <> payload_summary)
  let trimmed_title = string.trim(title)

  let has_slop_marker =
    string.contains(combined, "as an ai")
    || string.contains(combined, "как языковая модель")
    || string.contains(combined, "lorem ipsum")
    || string.contains(combined, "[tbd]")
    || string.contains(combined, "todo:")
    || string.contains(combined, "insert_here")

  let too_short = string.length(trimmed_title) < 12

  use <- bool.guard(
    when: has_slop_marker || too_short,
    return: Some(DocGraphViolation(
      detail: "ai_slop_or_low_signal_detected",
      normative: NormativeRef(
        regulation_code: "AI-ANTISLOP-SIGNAL",
        clause: "Sec. 9.1 (Anti-Slop & Minimum Semantic Density)",
        description: "Заблокирован низкокачественный ИИ-текст («нейрослоп»), незаполненный шаблон [TBD]/TODO или вырожденный заголовок",
      ),
    )),
  )

  None
}

/// Строгий контракт схемы API (TypeSpec / Schemathesis Property Invariant):
/// Проверяет соблюдение граничных инвариантов идентификатора документа и верхнего предела суммы,
/// исключая переполнение разрядности и неканонические ключи (OPENAPI-TYPESPEC-STRICT).
pub fn verify_strict_contract_bounds(
  doc_id: String,
  amount_sesterces: Int,
  max_contract_ceiling: Int,
) -> Option(FrontierViolation) {
  let id_len = string.length(string.trim(doc_id))
  let invalid_id = id_len < 4 || id_len > 64
  let out_of_bounds =
    amount_sesterces <= 0 || amount_sesterces > max_contract_ceiling

  use <- bool.guard(
    when: invalid_id || out_of_bounds,
    return: Some(DocGraphViolation(
      detail: "schema_contract_bounds_breach ("
        <> doc_id
        <> ":"
        <> int.to_string(amount_sesterces)
        <> ")",
      normative: NormativeRef(
        regulation_code: "OPENAPI-TYPESPEC-STRICT",
        clause: "Sec. 9.2 (TypeSpec & Schemathesis Property Bound)",
        description: "Нарушен строгий контракт схемы API: идентификатор или сумма выходят за допустимые границы спецификации OpenAPI 3.1",
      ),
    )),
  )

  None
}
