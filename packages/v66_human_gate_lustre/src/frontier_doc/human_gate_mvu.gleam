//// R&D v66.1 («Архимед»): чистая MVU-модель Human Gate (#fd-v66-gate) на Gleam под Lustre.
////
//// Реализует пункт 6 аудита Claude («модель UI в Lustre как чистая функция update тестируется
//// без браузера») + инварианты дорожной карты v66.1 (анти-штамповка из Palantir / EU AI Act ст. 14):
//// 1. 4-уровневая матрица допуска ИИ (Level0..Level3) и онтология v65.2.0 (Rule / Record / Informal).
//// 2. Span Provenance: каждое извлечённое поле хранит точную ссылку на фрагмент исходника.
//// 3. Когнитивное принуждение для высокорисковых документов: одобрение заблокировано, пока
////    человек не провёл на карточке >= min_review_seconds_high_risk (15 с) и не подтвердил
////    критическую цифру вручную.
//// 4. Телеметрия качества надзора: отслеживание override_rate (доли правок/отклонений человеком);
////    при >= 5 решениях и падении override_rate ниже 5% поднимается флаг rubber_stamping_warning.
//// 5. Жёсткие запреты: SIGNATORY_NOT_HUMAN (ИИ не утверждает), INFORMAL_CLASS_NOT_ISSUABLE.
////
//// Clean-Room MIT. Zero-PII.

import gleam/option.{type Option, None, Some}

pub const default_min_review_seconds_high_risk = 15

pub const default_override_rate_warn_floor_pct = 5

pub type ActorKind {
  HumanMchd003
  AiAgent
}

pub type EntityClass {
  Rule
  Record
  Informal
}

pub type AgentPolicyLevel {
  Level0Forbidden
  Level1ReadOnly
  Level2DraftHumanGate
  Level3DeterministicAuto
}

pub type SpanProvenance {
  SpanProvenance(
    field_name: String,
    extracted_value: String,
    source_excerpt: String,
    source_sha256: String,
  )
}

pub type GateDecision {
  PendingReview
  ApprovedByHuman
  RejectedByHuman(reason: String)
  EscalatedToRecord
}

pub type GateBlockReason {
  SignatoryNotHuman
  InformalClassNotIssuable
  Level0AiForbidden
  ReviewTooFast(elapsed_sec: Int, required_sec: Int)
  CriticalFigureNotConfirmed
  UnresolvedWordDiffs
}

pub type SupervisionTelemetry {
  SupervisionTelemetry(
    total_decisions: Int,
    human_overrides: Int,
    rubber_stamping_warning: Bool,
  )
}

pub type HumanGateModel {
  HumanGateModel(
    doc_uuid: String,
    entity_class: EntityClass,
    policy_level: AgentPolicyLevel,
    actor: ActorKind,
    high_risk: Bool,
    has_unresolved_diffs: Bool,
    elapsed_review_sec: Int,
    critical_figure_confirmed: Bool,
    provenance_spans: List(SpanProvenance),
    decision: GateDecision,
    last_block: Option(GateBlockReason),
    telemetry: SupervisionTelemetry,
  )
}

pub type Msg {
  TickReviewSecond(delta_sec: Int)
  ConfirmCriticalFigure
  AttemptApprove
  RejectWithOverride(reason: String)
  EscalateInformalToRecord
}

pub fn init(
  doc_uuid: String,
  entity_class: EntityClass,
  policy_level: AgentPolicyLevel,
  actor: ActorKind,
  high_risk: Bool,
  has_unresolved_diffs: Bool,
  provenance_spans: List(SpanProvenance),
) -> HumanGateModel {
  HumanGateModel(
    doc_uuid: doc_uuid,
    entity_class: entity_class,
    policy_level: policy_level,
    actor: actor,
    high_risk: high_risk,
    has_unresolved_diffs: has_unresolved_diffs,
    elapsed_review_sec: 0,
    critical_figure_confirmed: False,
    provenance_spans: provenance_spans,
    decision: PendingReview,
    last_block: None,
    telemetry: SupervisionTelemetry(
      total_decisions: 0,
      human_overrides: 0,
      rubber_stamping_warning: False,
    ),
  )
}

pub fn can_approve(model: HumanGateModel) -> Result(Nil, GateBlockReason) {
  case model.actor {
    AiAgent -> Error(SignatoryNotHuman)
    HumanMchd003 ->
      case model.entity_class {
        Informal -> Error(InformalClassNotIssuable)
        _ ->
          case model.policy_level {
            Level0Forbidden -> Error(Level0AiForbidden)
            _ ->
              case model.has_unresolved_diffs {
                True -> Error(UnresolvedWordDiffs)
                False ->
                  case model.high_risk {
                    False -> Ok(Nil)
                    True ->
                      case
                        model.elapsed_review_sec
                        < default_min_review_seconds_high_risk
                      {
                        True ->
                          Error(ReviewTooFast(
                            elapsed_sec: model.elapsed_review_sec,
                            required_sec: default_min_review_seconds_high_risk,
                          ))
                        False ->
                          case model.critical_figure_confirmed {
                            True -> Ok(Nil)
                            False -> Error(CriticalFigureNotConfirmed)
                          }
                      }
                  }
              }
          }
      }
  }
}

fn record_telemetry(
  prev: SupervisionTelemetry,
  is_override: Bool,
) -> SupervisionTelemetry {
  let total = prev.total_decisions + 1
  let overrides = case is_override {
    True -> prev.human_overrides + 1
    False -> prev.human_overrides
  }
  let rate_pct = overrides * 100 / total
  let warn = total >= 5 && rate_pct < default_override_rate_warn_floor_pct
  SupervisionTelemetry(
    total_decisions: total,
    human_overrides: overrides,
    rubber_stamping_warning: warn,
  )
}

/// Чистая функция MVU update для Lustre (полностью тестируется без браузера).
pub fn update(model: HumanGateModel, msg: Msg) -> HumanGateModel {
  case msg {
    TickReviewSecond(delta) ->
      case delta > 0 {
        True ->
          HumanGateModel(
            ..model,
            elapsed_review_sec: model.elapsed_review_sec + delta,
          )
        False -> model
      }

    ConfirmCriticalFigure ->
      HumanGateModel(..model, critical_figure_confirmed: True)

    AttemptApprove ->
      case can_approve(model) {
        Ok(Nil) ->
          HumanGateModel(
            ..model,
            decision: ApprovedByHuman,
            last_block: None,
            telemetry: record_telemetry(model.telemetry, False),
          )
        Error(reason) -> HumanGateModel(..model, last_block: Some(reason))
      }

    RejectWithOverride(reason) ->
      HumanGateModel(
        ..model,
        decision: RejectedByHuman(reason),
        last_block: None,
        telemetry: record_telemetry(model.telemetry, True),
      )

    EscalateInformalToRecord ->
      case model.entity_class {
        Informal ->
          HumanGateModel(
            ..model,
            entity_class: Record,
            decision: EscalatedToRecord,
            last_block: None,
          )
        _ -> model
      }
  }
}
