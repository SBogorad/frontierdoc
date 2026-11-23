//// v54: юнит-тесты чистых помощников экрана «Маршруты».

import gleam/list
import gleam/option
import gleam/string
import gleeunit/should
import routes

const validation_bad =
  "ok:{\"valid\":false,\"issues\":[{\"severity\":\"error\",\"code\":\"start-event-missing\",\"message\":\"Процесс BPMN должен содержать хотя бы одно стартовое событие.\",\"elementId\":null}]}"

const validation_bad_json =
  "ok:{\"valid\":false,\"issues\":[{\"severity\":\"error\",\"code\":\"model-json-invalid\",\"message\":\"Не удалось разобрать JSON модели BPMN: missing field `nodes` at line 1 column 2\",\"elementId\":null}]}"

const simulation_ok =
  "ok:{\"completedRuns\":100,\"minDurationMs\":1203110,\"meanDurationMs\":1760634,\"p50DurationMs\":1780823,\"p90DurationMs\":2210534,\"p95DurationMs\":2253103,\"meanCost\":1073.7560533333335,\"roleUtilization\":[{\"role\":\"Согласующий\",\"capacity\":1,\"meanWorkloadMs\":1160634,\"meanWaitingMs\":0,\"utilization\":0.6592136696212841},{\"role\":\"Контролёр\",\"capacity\":2,\"meanWorkloadMs\":600000,\"meanWaitingMs\":0,\"utilization\":0.17039316518935793}],\"onTimeRate\":1.0}"

const simulation_without_sla =
  "ok:{\"completedRuns\":10,\"minDurationMs\":1000,\"meanDurationMs\":1000,\"p50DurationMs\":1000,\"p90DurationMs\":1000,\"p95DurationMs\":1000,\"meanCost\":12.5,\"roleUtilization\":[],\"onTimeRate\":null}"

pub fn demo_model_has_required_sections_test() {
  should.be_true(string.contains(routes.demo_model_json, "\"nodes\""))
  should.be_true(string.contains(routes.demo_model_json, "\"flows\""))
  should.be_true(string.contains(routes.demo_model_json, "slaTargetMs"))
  should.be_true(string.contains(routes.demo_model_json, "₽") == False)
}

pub fn validation_issues_are_russian_test() {
  let assert Ok(report) = routes.parse_validation(validation_bad)
  should.equal(report.message, routes.validation_problems)
  should.equal(report.issues, [
    "Добавьте стартовое событие маршрута.",
  ])
  should.be_true(string.contains(report.message, "{") == False)
}

pub fn model_parse_error_is_localized_test() {
  let assert Ok(report) = routes.parse_validation(validation_bad_json)
  let assert [text] = report.issues
  should.be_true(string.contains(text, "missing field") == False)
  should.be_true(string.contains(text, "nodes`") == False)
  should.be_true(string.contains(
    text,
    "Не удалось разобрать описание маршрута.",
  ))
}

pub fn successful_validation_has_no_issues_test() {
  let assert Ok(report) =
    routes.parse_validation("ok:{\"valid\":true,\"issues\":[]}")
  should.equal(report.message, routes.validation_ok)
  should.equal(report.issues, [])
}

pub fn simulation_is_decoded_test() {
  let assert Ok(sim) = routes.parse_simulation(simulation_ok)
  should.equal(sim.completed_runs, 100)
  should.equal(routes.format_duration(sim.min_duration_ms), "20,1 мин")
  should.equal(routes.format_duration(sim.mean_duration_ms), "29,3 мин")
  should.equal(routes.format_rubles(sim.mean_cost), "1 074 ₽")
  should.equal(list.length(sim.role_loads), 2)
  should.equal(routes.on_time_text(sim.on_time_rate), "100 %")
}

pub fn simulation_without_sla_uses_russian_placeholder_test() {
  let assert Ok(sim) = routes.parse_simulation(simulation_without_sla)
  should.equal(sim.on_time_rate, option.None)
  should.equal(routes.on_time_text(sim.on_time_rate), routes.no_sla)
  should.equal(routes.bottleneck(sim), option.None)
}

pub fn bottleneck_is_most_loaded_role_test() {
  let assert Ok(sim) = routes.parse_simulation(simulation_ok)
  let assert option.Some(load) = routes.bottleneck(sim)
  should.equal(load.role, "Согласующий")
  should.equal(routes.format_percent(load.utilization), "65,9 %")
}

pub fn duration_units_are_human_readable_test() {
  should.equal(routes.format_duration(500.0), "500 мс")
  should.equal(routes.format_duration(1200.0), "1,2 с")
  should.equal(routes.format_duration(90_000.0), "1,5 мин")
  should.equal(routes.format_duration(3_600_000.0), "1 ч")
}

pub fn rubles_are_grouped_test() {
  should.equal(routes.format_rubles(1073.756), "1 074 ₽")
  should.equal(routes.format_rubles(1_500_000.0), "1 500 000 ₽")
  should.equal(routes.format_rubles(0.0), "0 ₽")
}

pub fn seed_keeps_leading_zeros_and_rejects_letters_test() {
  should.equal(routes.validate_seed("1720"), Ok("1720"))
  should.equal(routes.validate_seed(" 0001720 "), Ok("0001720"))
  should.equal(routes.validate_seed("17x20"), Error(routes.seed_error))
  should.equal(routes.validate_seed("  "), Error(routes.seed_error))
}

pub fn runs_are_limited_test() {
  should.equal(routes.parse_runs("100"), Ok(100))
  should.equal(routes.parse_runs("1"), Ok(1))
  should.equal(routes.parse_runs("0"), Error(routes.runs_error))
  should.equal(routes.parse_runs("10001"), Error(routes.runs_error))
  should.equal(routes.parse_runs("много"), Error(routes.runs_error))
}

pub fn ffi_errors_are_localized_test() {
  should.equal(
    routes.unwrap_ffi("error:boom", routes.validation_error),
    Error(routes.validation_error),
  )
  should.equal(
    routes.parse_imported_model("error:unsupported file"),
    Error(routes.import_bad_file),
  )
  should.equal(routes.export_note("ok:downloaded"), routes.export_ok)
  should.equal(routes.export_note("error:denied"), routes.export_error)
}

pub fn ui_texts_have_no_foreign_currency_test() {
  list.each(routes.ui_texts(), fn(text) {
    should.be_true(string.contains(text, "€") == False)
    should.be_true(string.contains(text, "error:") == False)
    should.be_true(string.contains(text, "undefined") == False)
  })
}
