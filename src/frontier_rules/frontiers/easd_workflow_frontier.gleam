//// Фронтир 18: Регламенты Единой автоматизированной системы документооборота Корпорация «Синтез» (Открытая СЭД и РМР)
//// по Типовому регламенту СЭД (ГОСТ Р 7.0.97-2016 / ISO 15489) «Инструкция по делопроизводству и документированию управленческой
//// деятельности в Корпорация «Синтез»», Регламенту оперативного согласования SLA и ГОСТ Р 7.0.97-2016.
//// Проверяет 4 строгих делопроизводственных инварианта Открытая СЭД:
//// 1) `EASD-RK-MANDATORY-REQUISITES`: Полнота Регистрационной Карточки (РК) и текста в Редакторе документа Открытая СЭД
////    перед регистрацией во Входящих/Исходящих/Внутренних ОРД (содержательный текст `>= min_body_chars`,
////    минимум 1 адресат рассылки и положительный номер редакции `editor_revision >= 1`);
//// 2) `EASD-APPROVAL-SHEET-GATE`: Турникет Листа согласования (визирования причастными подразделениями ЦД, ДЛ-02, ЦЮ, ДЭиФ)
////    перед передачей проекта документа в папку «На подпись руководителю (РМР)»: запрет передачи при наличии неснятых
////    замечаний/возвратов на доработку (`unresolved_remarks_count == 0`) и при неполном комплекте виз (`collected_visas < required_visas`);
//// 3) `EASD-RESOLUTION-CONTROL-CLOSURE`: Контроль исполнения резолюций руководителя и поручений в Открытая СЭД:
////    запрет снятия контрольного поручения с контроля без назначенного ответственного исполнителя (`отв.`),
////    валидного срока и прикреплённого отчёта об исполнении (`execution_report_chars >= 10`);
//// 4) `EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM`: Контроль карточки Совещания при РК (`M1–M4` ТЗ f3.md):
////    обязательная связка с повесткой/РК, достижение кворума подтверждённых участников и идемпотентность подтверждения участия (`duplicate_rsvp_events == 0`).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Контроль обязательных реквизитов Регистрационной Карточки (РК) и текста в Редакторе Открытая СЭД (EASD-RK-MANDATORY-REQUISITES)
pub fn verify_easd_registration_card(
  rk_number: String,
  body_text_chars: Int,
  min_body_chars: Int,
  addressees_count: Int,
  editor_revision: Int,
) -> Option(FrontierViolation) {
  let invalid_rk =
    body_text_chars < min_body_chars
    || min_body_chars < 20
    || addressees_count < 1
    || editor_revision < 1

  use <- bool.guard(
    when: invalid_rk,
    return: Some(DocGraphViolation(
      detail: "easd_rk_incomplete ("
        <> rk_number
        <> ": chars="
        <> int.to_string(body_text_chars)
        <> "/"
        <> int.to_string(min_body_chars)
        <> ", addressees="
        <> int.to_string(addressees_count)
        <> ", rev="
        <> int.to_string(editor_revision)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-RK-MANDATORY-REQUISITES",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) (Инструкция по делопроизводству в Открытая СЭД, разд. 2 и 5) / ГОСТ Р 7.0.97-2016",
        description: "Регистрация РК в Открытая СЭД отклонена: текст проекта в редакторе документа короче норматива, не указаны адресаты рассылки или некорректна версия редакции",
      ),
    )),
  )

  None
}

/// Контроль Листа согласования (визирования ЦД/ДЛ-02/ЦЮ) перед направлением проекта на подпись в РМР (EASD-APPROVAL-SHEET-GATE)
pub fn verify_easd_approval_sheet_before_sign(
  rk_number: String,
  collected_visas_count: Int,
  required_visas_count: Int,
  unresolved_remarks_count: Int,
) -> Option(FrontierViolation) {
  let approval_incomplete =
    required_visas_count < 1
    || collected_visas_count < required_visas_count
    || unresolved_remarks_count > 0

  use <- bool.guard(
    when: approval_incomplete,
    return: Some(DocGraphViolation(
      detail: "easd_approval_sheet_blocked ("
        <> rk_number
        <> ": visas="
        <> int.to_string(collected_visas_count)
        <> "/"
        <> int.to_string(required_visas_count)
        <> ", remarks="
        <> int.to_string(unresolved_remarks_count)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-APPROVAL-SHEET-GATE",
        clause: "Инструкция по делопроизводству Корпорация «Синтез» п. 2.37 & Регламент оперативного согласования SLA (Лист согласования Открытая СЭД)",
        description: "Передача проекта документа на подписание руководителю (РМР) заблокирована: не собраны обязательные визы в листе согласования Открытая СЭД или имеются неснятые замечания (возврат на доработку)",
      ),
    )),
  )

  None
}

/// Контроль закрытия резолюции руководителя и снятия поручения с контроля в Открытая СЭД (EASD-RESOLUTION-CONTROL-CLOSURE)
pub fn verify_easd_resolution_control_closure(
  instruction_id: String,
  has_responsible_executor: Bool,
  deadline_hours: Int,
  execution_report_chars: Int,
) -> Option(FrontierViolation) {
  let cannot_close_control =
    !has_responsible_executor
    || deadline_hours <= 0
    || execution_report_chars < 10

  use <- bool.guard(
    when: cannot_close_control,
    return: Some(DocGraphViolation(
      detail: "easd_resolution_closure_denied ("
        <> instruction_id
        <> ": report_chars="
        <> int.to_string(execution_report_chars)
        <> ", deadline_h="
        <> int.to_string(deadline_hours)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-RESOLUTION-CONTROL-CLOSURE",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) разд. 4 (Направление входящих документов на доклад и контроль исполнения поручений в Открытая СЭД)",
        description: "Запрещено снятие контрольного поручения Открытая СЭД с контроля: не назначен ответственный исполнитель (отв.), не задан срок или отсутствует содержательный отчёт об исполнении",
      ),
    )),
  )

  None
}

/// Контроль кворума участников совещания при РК и идемпотентности подтверждения участия M1-M4 (EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM)
pub fn verify_meeting_quorum_and_idempotent_rsvp(
  meeting_id: String,
  confirmed_participants: Int,
  required_quorum: Int,
  duplicate_rsvp_events: Int,
  has_agenda_link: Bool,
) -> Option(FrontierViolation) {
  let meeting_invalid =
    required_quorum < 1
    || confirmed_participants < required_quorum
    || duplicate_rsvp_events > 0
    || !has_agenda_link

  use <- bool.guard(
    when: meeting_invalid,
    return: Some(DocGraphViolation(
      detail: "easd_meeting_quorum_or_rsvp_invalid ("
        <> meeting_id
        <> ": confirmed="
        <> int.to_string(confirmed_participants)
        <> "/"
        <> int.to_string(required_quorum)
        <> ", dup_rsvp="
        <> int.to_string(duplicate_rsvp_events)
        <> ")",
      normative: NormativeRef(
        regulation_code: "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM",
        clause: "Типовой регламент СЭД (ГОСТ Р 7.0.97-2016) п. 3.18 / Протоколы коллегиальных совещаний (M1-M5)",
        description: "Утверждение карточки и протокола совещания заблокировано: отсутствует привязка к повестке РК, не набран кворум подтверждённых участников или нарушена идемпотентность отметки участия",
      ),
    )),
  )

  None
}
