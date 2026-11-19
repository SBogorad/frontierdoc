//// Фронтир #26: Архивное делопроизводство, экспертиза ценности документов (ЭПК),
//// годовые разделы описей дел постоянного/долговременного хранения и Акты о выделении к уничтожению документов
//// с истекшими сроками хранения (Раздел 6 Типового регламента СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489) и ISO 15489).
//// Проверяет 3 детерминированных инварианта архивного контура СЭД:
//// 1) `CORP-ARCHIVE-RETENTION-EXPIRY-GATE`: Запрет включения дела в акт о выделении к уничтожению, если фактический
////    срок хранения меньше нормативного по Номенклатуре дел (`фактический_срок < нормативный_срок`)
////    или дело имеет отметку постоянного хранения (`is_permanent_storage == True`);
//// 2) `CORP-EPK-DESTRUCTION-LOCK`: Запрет утверждения акта о выделении к уничтожению без подписанного протокола
////    Экспертно-проверочной комиссии (`нет_протокола_ЭПК`), при наличии незакрытых контрольных поручений
////    (`открытые_поручения > 0`) или активного судебного запрета (`legal_hold_active == True`);
//// 3) `CORP-ARCHIVAL-INVENTORY-HANDOVER`: Контроль полноты и хэш-сверки единиц хранения при передаче годового
////    раздела сводной описи дел в архив (`опись_ед != сверено_хэш_ед || !archivist_ukep_signed`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// 1. Контроль истечения нормативного срока хранения дела по Номенклатуре дел и запрета уничтожения дел постоянного хранения (CORP-ARCHIVE-RETENTION-EXPIRY-GATE)
pub fn verify_retention_expiry_before_destruction(
  delo_index: String,
  elapsed_retention_years: Int,
  normative_retention_years: Int,
  is_permanent_storage: Bool,
) -> Option(FrontierViolation) {
  let premature_or_permanent =
    elapsed_retention_years < normative_retention_years
    || is_permanent_storage
    || normative_retention_years <= 0
  use <- bool.guard(when: !premature_or_permanent, return: None)

  Some(DocGraphViolation(
    "Дело "
      <> delo_index
      <> " не может быть включено в акт о выделении к уничтожению: прошло "
      <> int.to_string(elapsed_retention_years)
      <> " л. при нормативе "
      <> int.to_string(normative_retention_years)
      <> " л. (или установлен статус «Постоянно»)",
    NormativeRef(
      regulation_code: "CORP-ARCHIVE-RETENTION-EXPIRY-GATE",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) разд. 6 (пп. 6.12–6.18) / Перечень Росархива",
      description: "Запрет выделения к уничтожению дел с неистекшим сроком хранения или дел постоянного хранения",
    ),
  ))
}

/// 2. Блокировка уничтожения без протокола ЭПК, при наличии открытых поручений или судебного удержания Legal Hold (CORP-EPK-DESTRUCTION-LOCK)
pub fn verify_epk_protocol_and_control_lock(
  act_id: String,
  epk_protocol_signed: Bool,
  open_control_resolutions: Int,
  legal_hold_active: Bool,
) -> Option(FrontierViolation) {
  let destruction_locked =
    !epk_protocol_signed || open_control_resolutions > 0 || legal_hold_active
  use <- bool.guard(when: !destruction_locked, return: None)

  Some(DocGraphViolation(
    "Акт о выделении к уничтожению "
      <> act_id
      <> " заблокирован: требуется утверждённый протокол ЭПК, 0 открытых поручений (сейчас: "
      <> int.to_string(open_control_resolutions)
      <> ") и отсутствие запрета Legal Hold",
    NormativeRef(
      regulation_code: "CORP-EPK-DESTRUCTION-LOCK",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 6.15 / ISO 15489-1 Sec. 9.9",
      description: "Обязательная экспертиза ценности документов ЭПК и блокировка уничтожения при открытых поручениях или Legal Hold",
    ),
  ))
}

/// 3. Контроль сдачи годовых разделов описей дел в архив и побитовой сверки контейнеров хранения (CORP-ARCHIVAL-INVENTORY-HANDOVER)
pub fn verify_archival_inventory_handover(
  inventory_id: String,
  inventory_units_count: Int,
  verified_hash_units_count: Int,
  archivist_ukep_signed: Bool,
) -> Option(FrontierViolation) {
  let handover_invalid =
    inventory_units_count <= 0
    || inventory_units_count != verified_hash_units_count
    || !archivist_ukep_signed
  use <- bool.guard(when: !handover_invalid, return: None)

  Some(DocGraphViolation(
    "Передача годового раздела описи дел "
      <> inventory_id
      <> " в архив отклонена: несовпадение числа единиц хранения с прошедшими SHA-256 сверку ("
      <> int.to_string(verified_hash_units_count)
      <> "/"
      <> int.to_string(inventory_units_count)
      <> ") или отсутствует УКЭП архивариуса",
    NormativeRef(
      regulation_code: "CORP-ARCHIVAL-INVENTORY-HANDOVER",
      clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 6.20–6.28 / ISO 14721 (OAIS)",
      description: "Стопроцентная хэш-верификация комплектности единиц хранения и УКЭП при приёме-передаче описей дел в архив",
    ),
  ))
}
