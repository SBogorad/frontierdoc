//// Фронтир 24: Внешний юридически значимый ЭДО (ФНС УПД 5.03 по Приказу № ЕД-7-26/970@ и онлайн-реестр
//// МЧД ЦПРР по Приказу № ЕД-7-26/648@), шлюз АС B2B-Клиринг (режим АСУ-АСУ и контроль резерва на Едином лицевом счёте ЕЛС
//// по Регламенту авансового клиринга ЕЛС) и Межведомственный электронный документооборот МЭДО с ФОИВ
//// (Постановление Правительства РФ № 754 и Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 2.66–2.67).
//// Проверяет 3 детерминированных инварианта внешнего контура СЭД:
//// 1) `FNS-970-UPD-MCHD003-CPRR-GATE`: Формализованный XML-пакет УПД обязан иметь актуальную версию формата
////    (`upd_format_version_x100 >= 502`, т.е. 5.02 / 5.03 по Приказу ФНС № ЕД-7-26/970@), активную неотменённую
////    доверенность МЧД 003 в реестре ЦПРР ФНС (`mchd_cprr_active == True`) и сумму в пределах лимита МЧД;
//// 2) `B2B-ELS-PREPAY-RESERVE-GATE`: Проведение электронной накладной ГУ-29, ведомости ФДУ-92 или акта ГУ-22
////    в АС B2B-Клиринг (режим АСУ-АСУ) разрешается только при подтверждённой УКЭП (`ukep_verified == True`) и наличии
////    на Едином лицевом счёте (ЕЛС, субсчёт № 4.1) свободного остатка не ниже начисленного сбора (`els_balance_rub >= etran_charge_rub`);
//// 3) `MEDO-754-FOIV-ENVELOPE-ACK`: Межведомственный пакет МЭДО (Минтранс России / Росжелдор / Госдума / СФ)
////    обязан иметь валидный паспорт контейнера МЭДО (`medo_passport_valid == True`), штамп УКЭП и соблюдать
////    регламентный срок исполнения (`elapsed_days <= statutory_deadline_days`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Контроль XML-формата УПД 5.03 (Приказ ФНС № ЕД-7-26/970@) и статуса МЧД 003 в реестре ЦПРР (FNS-970-UPD-MCHD003-CPRR-GATE)
pub fn verify_fns_upd970_and_cprr_mchd(
  upd_doc_id: String,
  upd_format_version_x100: Int,
  mchd_cprr_active: Bool,
  upd_amount_rub: Int,
  mchd_max_limit_rub: Int,
) -> Option(FrontierViolation) {
  let invalid_upd_or_mchd =
    upd_format_version_x100 < 502
    || !mchd_cprr_active
    || upd_amount_rub <= 0
    || mchd_max_limit_rub <= 0
    || upd_amount_rub > mchd_max_limit_rub

  use <- bool.guard(
    when: invalid_upd_or_mchd,
    return: Some(DocGraphViolation(
      detail: "fns_upd970_mchd_cprr_rejected ("
        <> upd_doc_id
        <> ": fmt="
        <> int.to_string(upd_format_version_x100)
        <> ", cprr="
        <> bool.to_string(mchd_cprr_active)
        <> ", rub="
        <> int.to_string(upd_amount_rub)
        <> "/"
        <> int.to_string(mchd_max_limit_rub)
        <> ")",
      normative: NormativeRef(
        regulation_code: "FNS-970-UPD-MCHD003-CPRR-GATE",
        clause: "Приказ ФНС России от 19.12.2023 № ЕД-7-26/970@ (УПД 5.03) & Приказ ФНС от 19.09.2023 № ЕД-7-26/648@ (МЧД 003 ЦПРР)",
        description: "Отклонён внешний пакет ЮЗЭДО: устаревший XML-формат УПД (требуется ≥ 5.02/5.03 по Приказу № ЕД-7-26/970@), отозвана МЧД 003 в реестре ЦПРР ФНС или превышен рублёвый лимит доверенности",
      ),
    )),
  )

  None
}

/// Контроль шлюза АС B2B-Клиринг (режим АСУ-АСУ) и предоплаты на Едином лицевом счёте ЕЛС субсчёт № 4.1 (B2B-ELS-PREPAY-RESERVE-GATE)
pub fn verify_etran_els_prepay_and_ukep(
  etran_doc_id: String,
  ukep_verified: Bool,
  els_subaccount_balance_rub: Int,
  etran_tariff_charge_rub: Int,
) -> Option(FrontierViolation) {
  let etran_blocked =
    !ukep_verified
    || etran_tariff_charge_rub <= 0
    || els_subaccount_balance_rub < etran_tariff_charge_rub

  use <- bool.guard(
    when: etran_blocked,
    return: Some(DocGraphViolation(
      detail: "etran_els_prepay_insufficient ("
        <> etran_doc_id
        <> ": els_rub="
        <> int.to_string(els_subaccount_balance_rub)
        <> " < charge_rub="
        <> int.to_string(etran_tariff_charge_rub)
        <> ", ukep="
        <> bool.to_string(ukep_verified)
        <> ")",
      normative: NormativeRef(
        regulation_code: "B2B-ELS-PREPAY-RESERVE-GATE",
        clause: "Регламент авансового клиринга ЕЛС пп. 1.2, 3.2, 5.3–5.4 (АС B2B-Клиринг АСУ-АСУ и резервирование на ЕЛС субсчёт № 4.1)",
        description: "Проведение документа (ГУ-29 / ФДУ-92 / ГУ-22) в АС B2B-Клиринг заблокировано: отсутствует действительная УКЭП или на Едином лицевом счёте (ЕЛС, субсчёт № 4.1) недостаточно средств для резервирования платежа",
      ),
    )),
  )

  None
}

/// Контроль межведомственного контейнера МЭДО с ФОИВ и сроков ответа (MEDO-754-FOIV-ENVELOPE-ACK)
pub fn verify_medo_foiv_envelope_and_sla(
  medo_packet_id: String,
  medo_passport_valid: Bool,
  foiv_ukep_attached: Bool,
  elapsed_days: Int,
  statutory_deadline_days: Int,
) -> Option(FrontierViolation) {
  let medo_invalid =
    !medo_passport_valid
    || !foiv_ukep_attached
    || elapsed_days < 0
    || statutory_deadline_days <= 0
    || elapsed_days > statutory_deadline_days

  use <- bool.guard(
    when: medo_invalid,
    return: Some(DocGraphViolation(
      detail: "medo_foiv_envelope_violation ("
        <> medo_packet_id
        <> ": passport="
        <> bool.to_string(medo_passport_valid)
        <> ", days="
        <> int.to_string(elapsed_days)
        <> "/"
        <> int.to_string(statutory_deadline_days)
        <> ")",
      normative: NormativeRef(
        regulation_code: "MEDO-754-FOIV-ENVELOPE-ACK",
        clause: "Постановление Правительства РФ от 22.09.2009 № 754 (Положение о МЭДО) & Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) пп. 2.66–2.67",
        description: "Пакет Межведомственного электронного документооборота (МЭДО ФОИВ) отклонён: нарушена структура паспорта контейнера МЭДО, отсутствует УКЭП или превышен регламентный срок подготовки ответа",
      ),
    )),
  )

  None
}
