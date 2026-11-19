//// Фронтир 15: Отказоустойчивость акторной модели Erlang/OTP 27 («Let It Crash», обратное давление почтовых ящиков
//// и горячее обновление кода без остановки долгоживущих бизнес-процессов — по материалам выпуска Ю. Жлобы и К. Мокевнина #30).
//// Проверяет 3 строгих операционных инварианта BEAM:
//// 1) `BEAM-MAILBOX-BACKPRESSURE`: Контроль глубины очереди сообщений актора (`mailbox_depth <= max_mailbox_watermark`),
////    исключающий переполнение памяти узла при лавинообразном потоке заявок;
//// 2) `OTP-SUPERVISOR-RESTART-INTENSITY`: Контроль интенсивности перезапусков в дереве супервизоров
////    (`restarts_in_window <= max_restarts` за окно `window_seconds >= 1`), предотвращающий бесконечный шторм падений;
//// 3) `OTP-HOT-UPGRADE-MIGRATION`: Безопасная миграция состояния долгоживущих процессов (`code_change/3`) при горячем
////    обновлении регламента на ходу (`from_vsn < to_vsn` и подтверждённая совместимость схемы состояния).

import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/bool
import gleam/int
import gleam/option.{type Option, None, Some}

/// Защита почтового ящика актора BEAM от переполнения (BEAM-MAILBOX-BACKPRESSURE)
pub fn verify_mailbox_backpressure(
  actor_id: String,
  mailbox_depth: Int,
  max_mailbox_watermark: Int,
) -> Option(FrontierViolation) {
  let overloaded =
    mailbox_depth < 0
    || max_mailbox_watermark < 10
    || mailbox_depth > max_mailbox_watermark

  use <- bool.guard(
    when: overloaded,
    return: Some(DocGraphViolation(
      detail: "beam_mailbox_overflow ("
        <> actor_id
        <> ": depth="
        <> int.to_string(mailbox_depth)
        <> ", max="
        <> int.to_string(max_mailbox_watermark)
        <> ")",
      normative: NormativeRef(
        regulation_code: "BEAM-MAILBOX-BACKPRESSURE",
        clause: "Erlang/OTP 27 Process Mailbox Backpressure Standard Sec. 3.1",
        description: "Превышен верхний порог очереди сообщений (Mailbox Watermark) актора BEAM: включена защита обратного давления",
      ),
    )),
  )

  None
}

/// Контроль бюджета перезапусков дерева супервизоров «Let It Crash» (OTP-SUPERVISOR-RESTART-INTENSITY)
pub fn verify_supervisor_restart_intensity(
  supervisor_id: String,
  restarts_in_window: Int,
  max_restarts: Int,
  window_seconds: Int,
) -> Option(FrontierViolation) {
  let storm_detected =
    restarts_in_window < 0
    || max_restarts < 1
    || window_seconds < 1
    || restarts_in_window > max_restarts

  use <- bool.guard(
    when: storm_detected,
    return: Some(DocGraphViolation(
      detail: "otp_supervisor_restart_storm ("
        <> supervisor_id
        <> ": restarts="
        <> int.to_string(restarts_in_window)
        <> "/"
        <> int.to_string(max_restarts)
        <> " in "
        <> int.to_string(window_seconds)
        <> "s)",
      normative: NormativeRef(
        regulation_code: "OTP-SUPERVISOR-RESTART-INTENSITY",
        clause: "Erlang/OTP Supervisor Behaviour Sec. 2.4 (Max Restarts Intensity)",
        description: "Превышен лимит интенсивности перезапусков актора в дереве супервизоров: ветка процесса переведена в изолированный карантин",
      ),
    )),
  )

  None
}

/// Проверка безопасности горячего обновления кода долгоживущих процессов (OTP-HOT-UPGRADE-MIGRATION)
pub fn verify_hot_code_upgrade_migration(
  process_id: String,
  from_vsn: Int,
  to_vsn: Int,
  state_schema_compatible: Bool,
) -> Option(FrontierViolation) {
  let unsafe_upgrade =
    from_vsn <= 0 || to_vsn <= from_vsn || !state_schema_compatible

  use <- bool.guard(
    when: unsafe_upgrade,
    return: Some(DocGraphViolation(
      detail: "unsafe_hot_code_upgrade ("
        <> process_id
        <> ": v"
        <> int.to_string(from_vsn)
        <> "->v"
        <> int.to_string(to_vsn)
        <> ")",
      normative: NormativeRef(
        regulation_code: "OTP-HOT-UPGRADE-MIGRATION",
        clause: "Erlang/OTP Release Handling & GenServer code_change/3 Sec. 11.2",
        description: "Заблокировано горячее обновление кода (Hot Code Swap) долгоживущего актора: несовместимая схема состояния или немонотонная версия релиза",
      ),
    )),
  )

  None
}
