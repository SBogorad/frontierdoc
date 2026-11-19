//// Фронтир 19: Каскадная отправка (рассылка) распоряжений, сверка визового и подписанного экземпляров
//// и мандатный фильтр Указателя рассылки Открытая СЭД Корпорация «Синтез» по Типовому регламенту СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489)
//// (пп. 2.61–2.63, п. 4.34, п. 5.39) и Регламенту оперативного согласования SLA.
//// Проверяет 3 детерминированных инварианта перед отправкой документа в сеть подразделений:
//// 1) `EASD-SIGNED-VISA-EXEMPLAR-MATCH`: Побитовое/хэш-совпадение текста, прошедшего Лист согласования
////    (`visa_exemplar_hash`), с текстом, предъявленным на отправку (`signed_exemplar_hash`), и отсутствие
////    правок после последней визы (`post_visa_edits_count == 0`);
//// 2) `EASD-DISTRIBUTION-LIST-COMPLETENESS`: Полнота Указателя рассылки Открытая СЭД (`recipient_units_count >= 1`,
////    присутствие всех обязательных причастных служб `mandatory_units_included == True` и валидный индекс маршрута);
//// 3) `EASD-RESTRICTED-ACCESS-RECIPIENT-GATE`: Мандатный шлюз получателей для документов с отметкой
////    «Ролевой доступ RBAC / 152-ФЗ» (п. 5.39 Типового регламента СЭД): запрет внешних неверифицированных адресатов
////    и проверка минимального ранга допуска подразделений (`min_recipient_clearance_rank >= required_clearance_rank`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Сверка идентичности текстов подписанного и визового экземпляров перед отправкой (EASD-SIGNED-VISA-EXEMPLAR-MATCH)
pub fn verify_signed_and_visa_exemplar_match(
  doc_id: String,
  visa_exemplar_hash: String,
  signed_exemplar_hash: String,
  post_visa_edits_count: Int,
) -> Option(FrontierViolation) {
  let exemplar_tampered =
    post_visa_edits_count > 0
    || visa_exemplar_hash != signed_exemplar_hash
    || visa_exemplar_hash == ""

  use <- bool.guard(
    when: exemplar_tampered,
    return: Some(DocGraphViolation(
      detail: "easd_exemplar_mismatch ("
        <> doc_id
        <> ": visa_hash="
        <> visa_exemplar_hash
        <> ", signed_hash="
        <> signed_exemplar_hash
        <> ", post_edits="
        <> int.to_string(post_visa_edits_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-SIGNED-VISA-EXEMPLAR-MATCH",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 2.61–2.63 (Сверка текстов подписанного и визового экземпляров перед рассылкой)",
        description: "Отправка распоряжения в Открытая СЭД приостановлена: текст подписанного экземпляра отличается от согласованного визового экземпляра или содержит правки после визирования",
      ),
    )),
  )

  None
}

/// Проверка полноты Указателя рассылки (УР) и обязательных причастных подразделений (EASD-DISTRIBUTION-LIST-COMPLETENESS)
pub fn verify_distribution_list_completeness(
  doc_id: String,
  recipient_units_count: Int,
  mandatory_units_included: Bool,
  has_valid_routing_index: Bool,
) -> Option(FrontierViolation) {
  let incomplete_list =
    recipient_units_count < 1
    || !mandatory_units_included
    || !has_valid_routing_index

  use <- bool.guard(
    when: incomplete_list,
    return: Some(DocGraphViolation(
      detail: "easd_distribution_list_incomplete ("
        <> doc_id
        <> ": recipients="
        <> int.to_string(recipient_units_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-DISTRIBUTION-LIST-COMPLETENESS",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 4.34 & Регламент оперативного согласования SLA (Указатель рассылки Открытая СЭД)",
        description: "Отправка заблокирована: в Указателе рассылки РК отсутствуют обязательные причастные подразделения (ЦД/ДЛ-02/ОЦ) или не присвоен маршрутный индекс",
      ),
    )),
  )

  None
}

/// Контроль допуска подразделений в Указателе рассылки для документов «Ролевой доступ RBAC / 152-ФЗ» (EASD-RESTRICTED-ACCESS-RECIPIENT-GATE)
pub fn verify_restricted_access_recipient_gate(
  doc_id: String,
  is_restricted_access: Bool,
  min_recipient_clearance_rank: Int,
  required_clearance_rank: Int,
  external_unverified_recipients: Int,
) -> Option(FrontierViolation) {
  let unauthorized_recipient =
    is_restricted_access
    && {
      external_unverified_recipients > 0
      || min_recipient_clearance_rank < required_clearance_rank
    }

  use <- bool.guard(
    when: unauthorized_recipient,
    return: Some(DocGraphViolation(
      detail: "easd_restricted_recipient_denied ("
        <> doc_id
        <> ": min_rank="
        <> int.to_string(min_recipient_clearance_rank)
        <> "/"
        <> int.to_string(required_clearance_rank)
        <> ", ext_unverified="
        <> int.to_string(external_unverified_recipients)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-RESTRICTED-ACCESS-RECIPIENT-GATE",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 5.39 (Допуск работников подразделений к документам с отметкой «Ограниченный доступ» в Открытая СЭД)",
        description: "Каскадная рассылка заблокирована: в список получателей документа с отметкой «Ограниченный доступ» включён внешний узел или подразделение с недостаточным рангом допуска",
      ),
    )),
  )

  None
}
