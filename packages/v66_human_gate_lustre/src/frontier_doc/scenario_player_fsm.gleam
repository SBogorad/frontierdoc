//// R&D v66.1.0 («Архимед»): каркас 3-режимного проигрывателя сценариев и раскладки UI на Gleam/Lustre.
////
//// Реализует блок «Архимеда» из задания №516:
//// 1. 3-сегментный переключатель режимов: Авто (AutoDemo) | С подсказкой (GuidedManual) | С ИИ (AiAssisted).
//// 2. Inline-подсказка Режима 2 высотой <= 72 px для ширины 390–412 px (0 попапов, 0 alert()).
//// 3. Шаги сценария ссылаются строго на corpus_case_id (без дублирования expected_codes).
//// 4. 4 целевых раздела UI + меню «Сервис» (<= 5 первичных действий above-the-fold на 390x844 px),
////    единственный экземпляр #fd-v66-gate (4 semantic-атрибута) и живой data-verdict-source
////    ("gleam-runtime" | "beam-runtime", без статического "generated").
////
//// Clean-Room MIT. Zero-PII. Двойной таргет BEAM + JS (только gleam_stdlib).

import gleam/list
import gleam/option.{type Option, None, Some}

pub const max_inline_hint_height_px = 72

pub const mobile_min_width_px = 390

pub const mobile_max_width_px = 412

pub const mobile_viewport_height_px = 844

pub const max_primary_actions_above_fold = 5

/// 3-сегментный переключатель режимов проигрывателя.
pub type ScenarioMode {
  AutoDemo
  GuidedManual
  AiAssisted
}

/// 4 целевых раздела UI v66.1.0 по канону №489.
pub type TargetSection {
  DocumentsAndSign
  OrdersAndBudget
  AiAssistantAndControl
  AuditMapAndScenarios
}

/// Живой источник вердикта панели (согласовано с Hermes №517 и №516).
pub type LiveVerdictSource {
  GleamRuntime
  BeamRuntime
}

/// Состояние вердикта на шаге сценария (fail-closed при Unavailable / Incomplete).
pub type StepVerdictKind {
  StepClean
  StepViolated(actual_codes: List(String))
  StepUnavailable(code: String)
  StepIncomplete(code: String)
}

/// Inline-карточка подсказки Режима 2 (без попапов и перекрытия экрана).
pub type InlineHint {
  InlineHint(
    what_to_do: String,
    why_rule_fires: String,
    height_px: Int,
    target_testid: String,
    uses_popup: Bool,
  )
}

/// Один шаг сценария строго по ссылке corpus_case_id.
pub type ScenarioStep {
  ScenarioStep(
    step_id: String,
    corpus_case_id: String,
    target_testid: String,
    hint: InlineHint,
    is_human_gate: Bool,
  )
}

pub type PlayerStatus {
  Idle
  Running(step_index: Int)
  Paused(step_index: Int)
  AwaitingHumanGate(step_index: Int)
  FinishedPass
  FinishedFail(reason: String)
}

/// 6 обязательных маркеров карточки итога для живой приёмки «Пробника».
pub type ResultCardAttrs {
  ResultCardAttrs(
    data_scenario_id: String,
    data_mode: String,
    data_actual_codes: String,
    data_expected_codes: String,
    data_result: String,
    data_timestamp: String,
  )
}

/// Контракт размещения единственного #fd-v66-gate и раскладки 4 разделов.
pub type HumanGatePlacement {
  HumanGatePlacement(
    dom_id: String,
    section: TargetSection,
    instance_count: Int,
    data_level: String,
    data_gate_fragment: String,
    data_override_rate: String,
    data_unstructured: String,
    verdict_source: LiveVerdictSource,
  )
}

pub type SectionSummary {
  SectionSummary(
    section: TargetSection,
    primary_actions_above_fold: Int,
    service_actions_hidden: Int,
  )
}

pub type LayoutValidationError {
  InvalidSectionCount(actual: Int)
  ActionBudgetExceeded(section: TargetSection, actual: Int, limit: Int)
  GateNotSingleInstance(actual: Int)
  GateWrongSection(actual: TargetSection)
  GateMissingSemanticAttr(attr_name: String)
  InvalidMobileHint(height_px: Int, uses_popup: Bool)
}

pub type ScenarioPlayerModel {
  ScenarioPlayerModel(
    scenario_id: String,
    section: TargetSection,
    mode: ScenarioMode,
    viewport_width_px: Int,
    steps: List(ScenarioStep),
    status: PlayerStatus,
    verdict_source: LiveVerdictSource,
    last_verdict: Option(StepVerdictKind),
  )
}

pub type PlayerMsg {
  SwitchMode(mode: ScenarioMode)
  StartScenario
  PauseScenario
  AdvanceStep(verdict: StepVerdictKind)
  ConfirmHumanGate(verdict: StepVerdictKind)
  ResetScenario
}

pub fn mode_label_ru(mode: ScenarioMode) -> String {
  case mode {
    AutoDemo -> "Авто"
    GuidedManual -> "С подсказкой"
    AiAssisted -> "С ИИ"
  }
}

pub fn mode_attr(mode: ScenarioMode) -> String {
  case mode {
    AutoDemo -> "auto-demo"
    GuidedManual -> "guided-manual"
    AiAssisted -> "ai-assisted"
  }
}

pub fn section_title_ru(section: TargetSection) -> String {
  case section {
    DocumentsAndSign -> "Документы и подпись"
    OrdersAndBudget -> "Поручения и бюджет"
    AiAssistantAndControl -> "ИИ-помощник и контроль"
    AuditMapAndScenarios -> "Аудит, карта и сценарии"
  }
}

pub fn verdict_source_attr(source: LiveVerdictSource) -> String {
  case source {
    GleamRuntime -> "gleam-runtime"
    BeamRuntime -> "beam-runtime"
  }
}

pub fn is_mobile_width(width_px: Int) -> Bool {
  width_px >= mobile_min_width_px && width_px <= mobile_max_width_px
}

pub fn validate_inline_hint(hint: InlineHint) -> Result(Nil, LayoutValidationError) {
  case
    hint.height_px > 0
    && hint.height_px <= max_inline_hint_height_px
    && !hint.uses_popup
  {
    True -> Ok(Nil)
    False -> Error(InvalidMobileHint(hint.height_px, hint.uses_popup))
  }
}

/// Проверяет контракт раскладки UI v66.1.0 (4 раздела, <= 5 действий, 1 экземпляр #fd-v66-gate).
pub fn validate_ui_layout(
  sections: List(SectionSummary),
  gate: HumanGatePlacement,
) -> Result(Nil, LayoutValidationError) {
  case list.length(sections) == 4 {
    False -> Error(InvalidSectionCount(list.length(sections)))
    True -> {
      let over_budget =
        list.find(sections, fn(s) {
          s.primary_actions_above_fold > max_primary_actions_above_fold
        })
      case over_budget {
        Ok(bad) ->
          Error(ActionBudgetExceeded(
            bad.section,
            bad.primary_actions_above_fold,
            max_primary_actions_above_fold,
          ))
        Error(Nil) ->
          case gate.dom_id == "fd-v66-gate", gate.instance_count == 1 {
            False, _ -> Error(GateMissingSemanticAttr("id=fd-v66-gate"))
            _, False -> Error(GateNotSingleInstance(gate.instance_count))
            True, True ->
              case gate.section {
                AiAssistantAndControl ->
                  case
                    gate.data_level != ""
                    && gate.data_gate_fragment != ""
                    && gate.data_override_rate != ""
                    && gate.data_unstructured != ""
                  {
                    True -> Ok(Nil)
                    False ->
                      Error(GateMissingSemanticAttr(
                        "data-level|data-gate-fragment|data-override-rate|data-unstructured",
                      ))
                  }
                other -> Error(GateWrongSection(other))
              }
          }
      }
    }
  }
}

pub fn init(
  scenario_id: String,
  section: TargetSection,
  viewport_width_px: Int,
  steps: List(ScenarioStep),
  verdict_source: LiveVerdictSource,
) -> ScenarioPlayerModel {
  ScenarioPlayerModel(
    scenario_id: scenario_id,
    section: section,
    mode: AutoDemo,
    viewport_width_px: viewport_width_px,
    steps: steps,
    status: Idle,
    verdict_source: verdict_source,
    last_verdict: None,
  )
}

fn step_at(steps: List(ScenarioStep), idx: Int) -> Option(ScenarioStep) {
  steps
  |> list.drop(idx)
  |> list.first
  |> option.from_result
}

pub fn update(
  model: ScenarioPlayerModel,
  msg: PlayerMsg,
) -> ScenarioPlayerModel {
  case msg {
    SwitchMode(new_mode) ->
      ScenarioPlayerModel(..model, mode: new_mode, status: Idle, last_verdict: None)

    ResetScenario ->
      ScenarioPlayerModel(..model, status: Idle, last_verdict: None)

    StartScenario ->
      case model.steps {
        [] -> ScenarioPlayerModel(..model, status: FinishedFail("empty_steps"))
        [first, ..] ->
          case model.mode, first.is_human_gate {
            AiAssisted, True ->
              ScenarioPlayerModel(..model, status: AwaitingHumanGate(0))
            _, _ -> ScenarioPlayerModel(..model, status: Running(0))
          }
      }

    PauseScenario ->
      case model.status {
        Running(idx) -> ScenarioPlayerModel(..model, status: Paused(idx))
        _ -> model
      }

    AdvanceStep(verdict) ->
      case verdict {
        StepUnavailable(code) ->
          ScenarioPlayerModel(
            ..model,
            status: FinishedFail(code),
            last_verdict: Some(verdict),
          )
        StepIncomplete(code) ->
          ScenarioPlayerModel(
            ..model,
            status: FinishedFail(code),
            last_verdict: Some(verdict),
          )
        _ ->
          case model.status {
            Running(idx) | Paused(idx) -> {
              let next_idx = idx + 1
              case step_at(model.steps, next_idx) {
                None ->
                  ScenarioPlayerModel(
                    ..model,
                    status: FinishedPass,
                    last_verdict: Some(verdict),
                  )
                Some(next_step) ->
                  case model.mode, next_step.is_human_gate {
                    AiAssisted, True ->
                      ScenarioPlayerModel(
                        ..model,
                        status: AwaitingHumanGate(next_idx),
                        last_verdict: Some(verdict),
                      )
                    _, _ ->
                      ScenarioPlayerModel(
                        ..model,
                        status: Running(next_idx),
                        last_verdict: Some(verdict),
                      )
                  }
              }
            }
            _ -> model
          }
      }

    ConfirmHumanGate(verdict) ->
      case model.status, verdict {
        AwaitingHumanGate(_), StepUnavailable(code) ->
          ScenarioPlayerModel(
            ..model,
            status: FinishedFail(code),
            last_verdict: Some(verdict),
          )
        AwaitingHumanGate(_), StepIncomplete(code) ->
          ScenarioPlayerModel(
            ..model,
            status: FinishedFail(code),
            last_verdict: Some(verdict),
          )
        AwaitingHumanGate(idx), _ -> {
          let next_idx = idx + 1
          case step_at(model.steps, next_idx) {
            None ->
              ScenarioPlayerModel(
                ..model,
                status: FinishedPass,
                last_verdict: Some(verdict),
              )
            Some(_) ->
              ScenarioPlayerModel(
                ..model,
                status: Running(next_idx),
                last_verdict: Some(verdict),
              )
          }
        }
        _, _ -> model
      }
  }
}
