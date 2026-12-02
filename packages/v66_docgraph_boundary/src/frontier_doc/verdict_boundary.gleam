//// R&D v66.1.0 («Архимед»): типизированный ADT Verdict, EngineFailure и профиль модулей подписи.
////
//// Закрывает на уровне типов Gleam (BEAM + JS, 0 нового ручного JS) все 4 дыры fail-open (№500–№502)
//// и расхождение счётчика модулей 13/18/32:
//// - Verdict = Clean | Violated | Unavailable | Incomplete (согласовано с VerdictV1 Hermes №517);
//// - sign_allowed/1 возвращает True строго при Clean с полным охватом (checked == profile_total);
//// - sign_profile_modules/0 фиксирует канонические 13 модулей профиля подписи (ядро Слоя I: 32);
//// - format_coverage_banner/1 выводит фактические числа без строковых литералов 18/27;
//// - VerdictSource (GleamRuntime | BeamRuntime) задаёт живой data-verdict-source без "generated".
////
//// Runtime-коды ENGINE-UNAVAILABLE / ENGINE-INCOMPLETE / FRONTIER-UNDECIDED живут строго здесь
//// и НЕ попадают в parity_corpus.json или FD_CODES замороженного Слоя I.
////
//// Clean-Room MIT. Zero-PII. Компилируется под BEAM и JS с голым gleam_stdlib.

import frontier_doc/doc_graph_boundary.{type GraphViolation}
import gleam/int
import gleam/list

pub const engine_module_count = 32

pub const sign_profile_count = 13

/// Живой источник вердикта для DOM-атрибута data-verdict-source (согласовано с Hermes №517).
pub type VerdictSource {
  GleamRuntime
  BeamRuntime
}

/// Причины fail-closed отказа движка (физически не смешиваются с Ok([])).
pub type EngineFailure {
  EngineUnavailable(detail: String)
  EngineIncomplete(missing_or_failed: List(String), detail: String)
  FrontierUndecided(module_name: String, detail: String)
}

/// Фактический охват проверки профиля подписи относительно ядра Слоя I.
pub type ProfileCoverage {
  ProfileCoverage(checked: Int, profile_total: Int, engine_total: Int)
}

/// Канонический ADT вердикта для UI и BEAM (4 состояния).
pub type Verdict {
  Clean(coverage: ProfileCoverage, source: VerdictSource)
  Violated(
    violations: List(GraphViolation),
    coverage: ProfileCoverage,
    source: VerdictSource,
  )
  Unavailable(failure: EngineFailure, source: VerdictSource)
  Incomplete(
    failure: EngineFailure,
    coverage: ProfileCoverage,
    source: VerdictSource,
  )
}

/// Типизированный исход проверки одного модуля профиля подписи.
pub type ModuleCheckResult {
  ModulePassed(module_name: String)
  ModuleViolated(module_name: String, violations: List(GraphViolation))
  ModuleFailed(module_name: String, error: String)
  ModuleUndecided(module_name: String)
}

/// Канонический профиль подписи (13 модулей, синхронизировано с contracts/ui_bridge_modules_v1.json).
pub fn sign_profile_modules() -> List(String) {
  [
    "doc_graph_frontier",
    "dispatch_frontier",
    "dlp_clearance_frontier",
    "lifecycle_frontier",
    "legal_hold_frontier",
    "eidas_signature_frontier",
    "semantic_clause_frontier",
    "opaque_permit_frontier",
    "contract_slop_frontier",
    "easd_workflow_frontier",
    "edms_ux_redline_hierarchy_frontier",
    "structured_authoring_frontier",
    "admin_feature_governance_frontier",
  ]
}

pub fn verdict_source_attr(source: VerdictSource) -> String {
  case source {
    GleamRuntime -> "gleam-runtime"
    BeamRuntime -> "beam-runtime"
  }
}

pub fn verdict_kind_attr(verdict: Verdict) -> String {
  case verdict {
    Clean(_, _) -> "clean"
    Violated(_, _, _) -> "violated"
    Unavailable(_, _) -> "unavailable"
    Incomplete(_, _, _) -> "incomplete"
  }
}

pub fn failure_code(failure: EngineFailure) -> String {
  case failure {
    EngineUnavailable(_) -> "ENGINE-UNAVAILABLE"
    EngineIncomplete(_, _) -> "ENGINE-INCOMPLETE"
    FrontierUndecided(_, _) -> "FRONTIER-UNDECIDED"
  }
}

/// Fail-closed предикат разрешения подписи: только Clean и только при полном охвате профиля.
pub fn sign_allowed(verdict: Verdict) -> Bool {
  case verdict {
    Clean(cov, _) ->
      cov.profile_total == sign_profile_count
      && cov.checked == cov.profile_total
      && cov.checked > 0
    Violated(_, _, _) -> False
    Unavailable(_, _) -> False
    Incomplete(_, _, _) -> False
  }
}

/// Честная строка баннера охвата (0 строковых литералов 18/27).
pub fn format_coverage_banner(coverage: ProfileCoverage) -> String {
  int.to_string(coverage.checked)
  <> " из "
  <> int.to_string(coverage.profile_total)
  <> " профильных (ядро: "
  <> int.to_string(coverage.engine_total)
  <> ")"
}

fn result_module_name(res: ModuleCheckResult) -> String {
  case res {
    ModulePassed(name) -> name
    ModuleViolated(name, _) -> name
    ModuleFailed(name, _) -> name
    ModuleUndecided(name) -> name
  }
}

/// Агрегирует результаты прогона профиля подписи в строгий fail-closed Verdict.
pub fn aggregate_profile_verdict(
  engine_ready: Bool,
  results: List(ModuleCheckResult),
  source: VerdictSource,
) -> Verdict {
  case engine_ready {
    False ->
      Unavailable(
        EngineUnavailable("Движок правил не загружен — подпись запрещена"),
        source,
      )
    True -> {
      let profile = sign_profile_modules()
      let present_names = list.map(results, result_module_name)
      let missing =
        list.filter(profile, fn(req) { !list.contains(present_names, req) })

      let failed_modules =
        list.filter_map(results, fn(r) {
          case r {
            ModuleFailed(name, _) -> Ok(name)
            _ -> Error(Nil)
          }
        })

      let undecided_modules =
        list.filter_map(results, fn(r) {
          case r {
            ModuleUndecided(name) -> Ok(name)
            _ -> Error(Nil)
          }
        })

      let checked_count =
        list.length(
          list.filter(results, fn(r) {
            case r {
              ModulePassed(name) | ModuleViolated(name, _) ->
                list.contains(profile, name)
              _ -> False
            }
          }),
        )

      let coverage =
        ProfileCoverage(
          checked: checked_count,
          profile_total: sign_profile_count,
          engine_total: engine_module_count,
        )

      let all_violations =
        list.flat_map(results, fn(r) {
          case r {
            ModuleViolated(_, vs) -> vs
            _ -> []
          }
        })

      let problems = list.append(missing, failed_modules)

      case problems, undecided_modules, all_violations {
        [_, ..], _, _ ->
          Incomplete(
            EngineIncomplete(
              missing_or_failed: problems,
              detail: "Профиль подписи выполнен не полностью",
            ),
            coverage,
            source,
          )
        [], [first_undecided, ..], _ ->
          Incomplete(
            FrontierUndecided(
              module_name: first_undecided,
              detail: "Модуль отклонил документ без кода причины",
            ),
            coverage,
            source,
          )
        [], [], [_, ..] -> Violated(all_violations, coverage, source)
        [], [], [] ->
          case checked_count == sign_profile_count {
            True -> Clean(coverage, source)
            False ->
              Incomplete(
                EngineIncomplete(
                  missing_or_failed: missing,
                  detail: "Фактический охват меньше профиля подписи",
                ),
                coverage,
                source,
              )
          }
      }
    }
  }
}
