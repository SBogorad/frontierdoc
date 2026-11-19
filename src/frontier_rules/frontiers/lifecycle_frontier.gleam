//// Формальный конечный автомат жизненного цикла документа (MoReq2010 M06 / ISO 15489 State Machine).
//// Гарантирует детерминированность переходов состояний, правило двух рук (4-Eyes Principle)
//// и запрет модификации отозванных или приостановленных актов.

import frontier_rules/domain/organization.{
  type ActorKind, DigitalEmployee, HumanOfficial,
}
import frontier_rules/frontiers/dispatch_frontier.{
  type FrontierViolation, DocGraphViolation, NormativeRef,
}
import gleam/option.{type Option, None, Some}

/// Строго типизированные состояния жизненного цикла документа в СЭД
pub type DocStatus {
  Draft
  Prechecked
  Broadcasted
  Quarantined
  Acknowledged
  QuorumReached
  Disputed
  Revoked
  SuspendedByParent
}

/// Допустимые переходы между состояниями по стандарту MoReq2010
pub fn verify_state_transition(
  from_status: DocStatus,
  to_status: DocStatus,
) -> Option(FrontierViolation) {
  let allowed = case from_status, to_status {
    Draft, Prechecked -> True
    Draft, Broadcasted -> True
    Draft, Quarantined -> True
    Prechecked, Broadcasted -> True
    Prechecked, Quarantined -> True
    Broadcasted, Acknowledged -> True
    Broadcasted, QuorumReached -> True
    Broadcasted, Disputed -> True
    Broadcasted, Revoked -> True
    Broadcasted, SuspendedByParent -> True
    Acknowledged, Revoked -> True
    QuorumReached, Revoked -> True
    QuorumReached, SuspendedByParent -> True
    Acknowledged, SuspendedByParent -> True
    Disputed, Revoked -> True
    Disputed, SuspendedByParent -> True
    _, _ -> False
  }

  case allowed {
    True -> None
    False ->
      Some(DocGraphViolation(
        detail: "nedopustimyj_perehod_sostoyaniya",
        normative: NormativeRef(
          regulation_code: "MOREQ-LIFECYCLE-FSM",
          clause: "Sec. 7.1 (Deterministic Record Lifecycle)",
          description: "Недопустимый переход состояния жизненного цикла документа (нарушение автомата MoReq2010)",
        ),
      ))
  }
}

/// Принцип разделения полномочий («Четыре глаза» / NIST Separation of Duties):
/// Субъект, подготовивший черновик как ИИ-агент, не может сам выступить утверждающим человеком,
/// а получатель в провинции не может квитировать собственный документ.
pub fn verify_separation_of_duties(
  drafter_name: String,
  approver_name: String,
  approver_kind: ActorKind,
) -> Option(FrontierViolation) {
  case approver_kind {
    DigitalEmployee(_, _) ->
      Some(DocGraphViolation(
        detail: "ai_cannot_be_final_approver (" <> approver_name <> ")",
        normative: NormativeRef(
          regulation_code: "NIST-SOD-4EYES",
          clause: "Sec. 4.5 (Separation of Duties / Four-Eyes Principle)",
          description: "Нарушен принцип разделения полномочий (4-Eyes): финальный акцепт требует независимого должностного лица-человека",
        ),
      ))
    HumanOfficial ->
      case drafter_name == approver_name {
        True ->
          Some(DocGraphViolation(
            detail: "same_actor_sod (" <> approver_name <> ")",
            normative: NormativeRef(
              regulation_code: "NIST-SOD-4EYES",
              clause: "Sec. 4.5 (Separation of Duties / Four-Eyes Principle)",
              description: "Нарушен принцип разделения обязанностей: составитель и утверждающий ревизор совпадают",
            ),
          ))
        False -> None
      }
  }
}
