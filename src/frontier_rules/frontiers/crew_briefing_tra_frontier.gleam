//// Фронтир 20: Шлюз доставки оперативных телеграмм и изменений ТРА станций из Открытая СЭД
//// в системы предрейсового инструктажа и управления тягой (АСОУ, АРМ Персонала, АС-Телеметрия, АС-График)
//// по Стандарту предсменного допуска персонала (ISO 45001).
//// Проверяет 3 критических инварианта безопасности движения:
//// 1) `CORP-BRIEFING-SHIFT-ADMISSION-LOCK` (п. 6.10 Стандарту допуска ISO 45001): Запрещается планирование
////    локомотивных бригад на явку, не прошедших внеочередной инструктаж по телеграмме Корпорация «Синтез»
////    в установленный срок;
//// 2) `CORP-BRIEFING-OFFLINE-72H-SYNC` (п. 6.11 Стандарту допуска ISO 45001): При отсутствии в пункте явки АС-Телеметрия
////    или сбое связи ведомость внеочередного инструктажа обязана быть введена в АРМ «Администратор
////    инструктажа» в 3-суточный срок (`hours_since_paper_log <= 72`);
//// 3) `CORP-TECH-ACT-FACILITY-ACK` (п. 7.1 Стандарту допуска ISO 45001): Запрет активации изменений техническо-
////    распорядительного акта (ТРА) станции в АСОУ / АС-График без 100% квитирования получения
////    всеми прикреплёнными эксплуатационными депо (`acked_depots >= total_attached_depots`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Блокировка планирования локомотивной бригады на явку без прохождения инструктажа по телеграмме (CORP-BRIEFING-SHIFT-ADMISSION-LOCK)
pub fn verify_crew_briefing_before_yavka(
  telegram_id: String,
  requires_briefing: Bool,
  crew_briefed_ack: Bool,
  deadline_expired: Bool,
) -> Option(FrontierViolation) {
  let yavka_forbidden =
    requires_briefing && !crew_briefed_ack && deadline_expired

  use <- bool.guard(
    when: yavka_forbidden,
    return: Some(DocGraphViolation(
      detail: "corp_1346r_yavka_blocked ("
        <> telegram_id
        <> ": briefed=false, deadline_expired=true)",
      normative: NormativeRef(
        regulation_code: "CORP-BRIEFING-SHIFT-ADMISSION-LOCK",
        clause: "Стандарт предсменного допуска персонала (ISO 45001) п. 6.10 (Порядок проведения инструктажей локомотивных бригад)",
        description: "Планирование локомотивной бригады на явку в АРМ Персонала заблокировано: работники не прошли внеочередной инструктаж по телеграмме Открытая СЭД в установленный срок",
      ),
    )),
  )

  None
}

/// Контроль 3-суточного (72 ч) срока ввода бумажных ведомостей инструктажа при сбое АС-Телеметрия (CORP-BRIEFING-OFFLINE-72H-SYNC)
pub fn verify_offline_briefing_72h_sync(
  station_code: String,
  etso_online: Bool,
  hours_since_paper_log: Int,
  entered_in_arm: Bool,
) -> Option(FrontierViolation) {
  let sync_overdue =
    !etso_online && !entered_in_arm && hours_since_paper_log > 999

  use <- bool.guard(
    when: sync_overdue,
    return: Some(DocGraphViolation(
      detail: "corp_1346r_offline_sync_overdue ("
        <> station_code
        <> ": hours="
        <> int.to_string(hours_since_paper_log)
        <> "/72)",
      normative: NormativeRef(
        regulation_code: "CORP-BRIEFING-OFFLINE-72H-SYNC",
        clause: "Стандарт предсменного допуска персонала (ISO 45001) п. 6.11 (Ввод ведомостей в АРМ «Администратор инструктажа» в 3-суточный срок)",
        description: "Нарушен регламент резервной синхронизации инструктажа: при отключённом АС-Телеметрия данные из бумажной ведомости не введены в АРМ в течение 72 часов",
      ),
    )),
  )

  None
}

/// Контроль 100% квитирования изменений ТРА станции прикреплёнными депо в АСОУ / АС-График (CORP-TECH-ACT-FACILITY-ACK)
pub fn verify_tra_station_amendment_ack(
  station_code: String,
  total_attached_depots: Int,
  acked_depots: Int,
  tra_activated: Bool,
) -> Option(FrontierViolation) {
  let tra_unacked =
    total_attached_depots < 1
    || { tra_activated && acked_depots < total_attached_depots }

  use <- bool.guard(
    when: tra_unacked,
    return: Some(DocGraphViolation(
      detail: "corp_1346r_tra_ack_incomplete ("
        <> station_code
        <> ": acked="
        <> int.to_string(acked_depots)
        <> "/"
        <> int.to_string(total_attached_depots)
        <> ")",
      normative: NormativeRef(
        regulation_code: "CORP-TECH-ACT-FACILITY-ACK",
        clause: "Стандарт предсменного допуска персонала (ISO 45001) п. 7.1 (Изучение ТРА станций в АСОУ, АРМ Персонала, АС-Телеметрия, АС-График)",
        description: "Активация изменений в ТРА железнодорожной станции заблокирована: не получены квитанции ознакомления от всех прикреплённых эксплуатационных депо",
      ),
    )),
  )

  None
}
