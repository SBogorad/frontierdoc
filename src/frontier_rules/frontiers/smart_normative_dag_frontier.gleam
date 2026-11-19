//// Фронтир 21: Машиночитаемые SMART-распоряжения, автоматическая каскадная отмена утративших силу актов
//// и математическая выверка числовых нормативов в тексте документа со структурированным JSON-пакетом
//// ЦЭД / АСОУ (Стандарт машиночитаемых нормативов и концепция «Нормативная документация как код»).
//// Проверяет 3 детерминированных инварианта:
//// 1) `SMART-DOC-SUPERSEDE-CASCADE`: При вводе нового распоряжения взамен ранее действовавшего акта
////    предшествующий документ обязан быть переведён в статус `superseded_archived` (`old_doc_still_active == False`);
//// 2) `SMART-DOC-PARAM-EXTRACT-VERIFY`: Числовой норматив, извлечённый из текста распоряжения (`text_param_x10`,
////    например `805` для норматива `80,5` по Узел Северный-Синтез 90100 ОЦ-2), обязан строго совпадать с параметром в JSON-пакете (`json_param_x10`);
//// 3) `SMART-DOC-CROSS-REF-INTEGRITY`: Все ссылочные нормативные акты в графе документа должны быть действующими
////    (`revoked_cross_refs_count == 0` и `total_cross_refs >= 1`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Контроль каскадной отмены предшествующего акта при выпуске заменяющего распоряжения (SMART-DOC-SUPERSEDE-CASCADE)
pub fn verify_smart_supersede_cascade(
  new_doc_id: String,
  replaces_existing_doc: Bool,
  old_doc_still_active: Bool,
  superseded_archived: Bool,
) -> Option(FrontierViolation) {
  let active_conflict =
    replaces_existing_doc && { old_doc_still_active || !superseded_archived }

  use <- bool.guard(
    when: active_conflict,
    return: Some(DocGraphViolation(
      detail: "smart_supersede_conflict ("
        <> new_doc_id
        <> ": old_active="
        <> bool.to_string(old_doc_still_active)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SMART-DOC-SUPERSEDE-CASCADE",
        clause: "Распоряжение Корпорация «Синтез» SMART-Стандарт разд. 4 & Стандарт SMART-документов (Каскадная отмена актов)",
        description: "Заблокирован ввод заменяющего распоряжения: предшествующий нормативный акт не переведён в архив (возникает коллизия двух одновременно действующих норм)",
      ),
    )),
  )

  None
}

/// Сверка числовых параметров в тексте распоряжения с машиночитаемым JSON-пакетом ЦЭД/АСОУ (SMART-DOC-PARAM-EXTRACT-VERIFY)
pub fn verify_smart_param_extract_match(
  doc_id: String,
  station_or_metric_code: String,
  text_param_x10: Int,
  json_param_x10: Int,
) -> Option(FrontierViolation) {
  let param_mismatch =
    text_param_x10 <= 0
    || json_param_x10 <= 0
    || text_param_x10 != json_param_x10

  use <- bool.guard(
    when: param_mismatch,
    return: Some(DocGraphViolation(
      detail: "smart_param_mismatch ("
        <> doc_id
        <> " ["
        <> station_or_metric_code
        <> "]: text_x10="
        <> int.to_string(text_param_x10)
        <> ", json_x10="
        <> int.to_string(json_param_x10)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SMART-DOC-PARAM-EXTRACT-VERIFY",
        clause: "Стандарт «Нормативная документация как код» п. 3.2 (Сверка текста ОРД и JSON-пакета АСОУ/ЦЭД)",
        description: "Отклонено SMART-распоряжение: числовой норматив в тексте документа расходится со значением в машиночитаемом JSON-пакете для производственной системы",
      ),
    )),
  )

  None
}

/// Проверка целостности и актуальности перекрёстных нормативных ссылок в графе документа (SMART-DOC-CROSS-REF-INTEGRITY)
pub fn verify_smart_cross_ref_integrity(
  doc_id: String,
  total_cross_refs: Int,
  revoked_cross_refs_count: Int,
) -> Option(FrontierViolation) {
  let broken_refs = total_cross_refs < 1 || revoked_cross_refs_count > 0

  use <- bool.guard(
    when: broken_refs,
    return: Some(DocGraphViolation(
      detail: "smart_broken_cross_refs ("
        <> doc_id
        <> ": total="
        <> int.to_string(total_cross_refs)
        <> ", revoked="
        <> int.to_string(revoked_cross_refs_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "SMART-DOC-CROSS-REF-INTEGRITY",
        clause: "Распоряжение Корпорация «Синтез» SMART-Стандарт п. 3.8 & Типовой регламент СЭД (Ссылочная целостность нормативной базы)",
        description: "Регистрация документа заблокирована: обнаружены ссылки на отменённые (утратившие силу) нормативные акты или отсутствует базовое основание",
      ),
    )),
  )

  None
}
