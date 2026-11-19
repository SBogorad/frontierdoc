//// Фронтир 28: Структурированное авторство без ручного форматирования (Zero-Formatting Structured Content Authoring / Content-First AST)
//// по мировым практикам RWS Structured Content Authoring, Paligo CCMS, Springer Nature Content-First и Amazon 6-Pager Culture.
//// Человек вводит исключительно смысловые блоки (Тезис, Причинно-следственная аргументация, Управленческое решение),
//// а реквизиты, справочные данные узлов и визуальную вёрстку формируют автошаблоны и цифровые ИИ-агенты.
//// Проверяет 4 детерминированных инварианта:
//// 1) `SCA-AST-ZERO-MANUAL-STYLE`: Полный запрет ручных тегов и стилей оформления (`raw_style_tags_count == 0`,
////    никаких `style=`, `<font`, `font-size`, `margin:`, `<table`, `\fontsize`);
//// 2) `SCA-AUTO-HEADER-IMMUTABLE`: Все реквизиты шапки, номера (`DOC-2026-XXXXX`), даты и роли сформированы
////    исключительно автошаблоном (`auto_populated_by_template == True` и `manual_header_overrides == 0`);
//// 3) `SCA-AGENT-REF-GROUNDED`: Каждый справочный блок (`AgentAutoReference`), подтянутый ИИ-агентом из реестра
////    (`SyntheticMasterRegistry`), имеет подтверждённый SHA-256 дайджест (`unverified_agent_refs == 0`);
//// 4) `SCA-SEMANTIC-COMPLETENESS`: Содержательная полнота смыслового AST-дерева перед автокомпиляцией
////    (`thesis_chars >= 20`, `decision_blocks_count >= 1`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Запрет ручного форматирования и встроенных визуальных стилей в смысловом AST (SCA-AST-ZERO-MANUAL-STYLE)
pub fn verify_zero_manual_formatting(
  doc_id: String,
  raw_style_tags_count: Int,
  manual_layout_tokens_count: Int,
) -> Option(FrontierViolation) {
  let manual_style_detected =
    raw_style_tags_count > 0 || manual_layout_tokens_count > 0

  use <- bool.guard(
    when: manual_style_detected,
    return: Some(DocGraphViolation(
      detail: "sca_manual_formatting_forbidden ("
        <> doc_id
        <> ": style_tags="
        <> int.to_string(raw_style_tags_count)
        <> ", layout_tokens="
        <> int.to_string(manual_layout_tokens_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SCA-AST-ZERO-MANUAL-STYLE",
        clause: "RWS Structured Content Authoring & Springer Nature Content-First Standard Sec. 1.1",
        description: "Отклонена ручная разметка оформления (style=, <font>, margin, ручные таблицы): автор вводит только чистую семантику, а вёрстку выполняет автошаблон",
      ),
    )),
  )

  None
}

/// Гарантия формирования реквизитов, номеров и дат исключительно автошаблоном (SCA-AUTO-HEADER-IMMUTABLE)
pub fn verify_auto_template_envelope(
  doc_id: String,
  auto_populated_by_template: Bool,
  manual_header_overrides: Int,
) -> Option(FrontierViolation) {
  let header_tampered =
    !auto_populated_by_template || manual_header_overrides > 0

  use <- bool.guard(
    when: header_tampered,
    return: Some(DocGraphViolation(
      detail: "sca_header_manual_override ("
        <> doc_id
        <> ": overrides="
        <> int.to_string(manual_header_overrides)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SCA-AUTO-HEADER-IMMUTABLE",
        clause: "Content-First Auto-Template Envelope Standard Sec. 2.1",
        description: "Заблокировано ручное редактирование регистрационных реквизитов шапки: номер, дата и мандат формируются автоматически из системного шаблона",
      ),
    )),
  )

  None
}

/// Проверка криптографической привязки справочных блоков ИИ-агентов к реестру (SCA-AGENT-REF-GROUNDED)
pub fn verify_agent_reference_blocks(
  doc_id: String,
  agent_ref_blocks_count: Int,
  unverified_agent_refs: Int,
) -> Option(FrontierViolation) {
  let ungrounded_refs = agent_ref_blocks_count < 1 || unverified_agent_refs > 0

  use <- bool.guard(
    when: ungrounded_refs,
    return: Some(DocGraphViolation(
      detail: "sca_ungrounded_agent_reference ("
        <> doc_id
        <> ": refs="
        <> int.to_string(agent_ref_blocks_count)
        <> ", unverified="
        <> int.to_string(unverified_agent_refs)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SCA-AGENT-REF-GROUNDED",
        clause: "SyntheticMasterRegistry SHA-256 Grounding Standard Sec. 3.1",
        description: "Справочный блок ИИ-агента не прошёл сверку SHA-256 дайджеста с эталонным реестром узлов: ручная подстановка цифр запрещена",
      ),
    )),
  )

  None
}

/// Проверка полноты смыслового дерева AST перед автоматической вёрсткой во все форматы (SCA-SEMANTIC-COMPLETENESS)
pub fn verify_structured_authoring_gate(
  doc_id: String,
  thesis_chars: Int,
  decision_blocks_count: Int,
) -> Option(FrontierViolation) {
  let incomplete_semantics = thesis_chars < 20 || decision_blocks_count < 1

  use <- bool.guard(
    when: incomplete_semantics,
    return: Some(DocGraphViolation(
      detail: "sca_semantic_ast_incomplete ("
        <> doc_id
        <> ": thesis_chars="
        <> int.to_string(thesis_chars)
        <> ", decisions="
        <> int.to_string(decision_blocks_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SCA-SEMANTIC-COMPLETENESS",
        clause: "Amazon 6-Pager Narrative & Action Decision Completeness Rule Sec. 4.1",
        description: "Смысловое дерево документа неполно: необходимо сформулировать содержательный тезис (≥ 20 символов) и минимум один блок управленческого решения",
      ),
    )),
  )

  None
}
