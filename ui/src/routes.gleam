//// v54 — экран «Маршруты»: локальная работа с движком board-core.
////
//// Здесь живут только чистые функции: разбор ответов WASM, приведение их к
//// русским сообщениям и форматирование чисел. Никаких сетевых вызовов.

import gleam/dynamic/decode
import gleam/float
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Issue {
  Issue(
    severity: String,
    code: String,
    message: String,
    element_id: Option(String),
  )
}

pub type Validation {
  Validation(valid: Bool, issues: List(Issue))
}

pub type RoleLoad {
  RoleLoad(
    role: String,
    capacity: Int,
    mean_workload_ms: Float,
    mean_waiting_ms: Float,
    utilization: Float,
  )
}

pub type Simulation {
  Simulation(
    completed_runs: Int,
    min_duration_ms: Float,
    mean_duration_ms: Float,
    p50_duration_ms: Float,
    p90_duration_ms: Float,
    p95_duration_ms: Float,
    mean_cost: Float,
    role_loads: List(RoleLoad),
    on_time_rate: Option(Float),
  )
}

pub type RouteValidation {
  RouteValidation(message: String, issues: List(String))
}

// ─── Тексты интерфейса (только русский; технические BPMN и Pxx допустимы) ──

pub const screen_title = "Маршруты"

pub const screen_hint =
  "Проверьте структуру маршрута и получите прогноз срока, стоимости и узкого места."

pub const primary_action = "Проверить и смоделировать маршрут"

pub const import_action = "Загрузить BPMN-файл"

pub const export_action = "Скачать BPMN-файл"

pub const model_label = "Описание маршрута"

pub const model_hint = "Вставьте описание графа BPMN или загрузите файл."

pub const seed_label = "Начальное значение (только цифры)"

pub const runs_label = "Число прогонов"

pub const validation_heading = "Проверка структуры"

pub const simulation_heading = "Прогноз маршрута"

pub const label_min = "Минимальная длительность"

pub const label_mean = "Средняя длительность"

pub const label_p50 = "P50 (медиана)"

pub const label_p90 = "P90"

pub const label_p95 = "P95"

pub const label_on_time = "Доля в срок"

pub const label_mean_cost = "Средняя стоимость"

pub const no_sla = "Норматив срока не задан"

pub const bottleneck_none = "Узкое место не определено: роли не указаны."

pub const bottleneck_prefix = "Узкое место"

pub const export_file_name = "frontierdoc-marshrut.bpmn"

pub const export_ok = "Файл BPMN сохранён на устройстве."

pub const export_error = "Не удалось сохранить BPMN-файл."

pub const import_ok = "BPMN-файл загружен."

pub const completed_runs_label = "Завершено прогонов"

pub const load_label = "Загрузка"

pub const wait_label = "Среднее ожидание"

pub const import_error =
  "Не удалось прочитать BPMN-файл. Проверьте, что файл содержит поддерживаемую схему."

pub const validation_ok = "Структура маршрута корректна."

pub const validation_problems = "Обнаружены проблемы в структуре маршрута:"

pub const validation_error = "Не удалось проверить структуру маршрута."

pub const import_bad_file =
  "Не удалось прочитать BPMN-файл. Проверьте, что файл содержит поддерживаемую схему."

pub const simulation_error = "Не удалось выполнить моделирование маршрута."

pub const seed_error = "Начальное значение должно содержать только цифры."

pub const runs_error = "Число прогонов должно быть от 1 до 10000."

pub const cancelled = "cancelled"

pub const default_seed = "1720"

pub const default_runs = "100"

/// Демонстрационный маршрут: два исполнителя, случайная длительность
/// согласования, норматив срока и стоимость в рублях.
pub const demo_model_json =
  "{\n"
  <> "  \"nodes\": [\n"
  <> "    { \"id\": \"start\", \"type\": \"startEvent\" },\n"
  <> "    { \"id\": \"soglasovanie\", \"type\": \"userTask\", \"name\": \"Согласование с отделом\",\n"
  <> "      \"durationDistribution\": \"uniform\", \"durationMinMs\": 600000,\n"
  <> "      \"durationModeMs\": 1200000, \"durationMaxMs\": 1800000,\n"
  <> "      \"resourceRole\": \"Согласующий\", \"costPerHour\": 2400 },\n"
  <> "    { \"id\": \"proverka\", \"type\": \"serviceTask\", \"name\": \"Проверка пакета\",\n"
  <> "      \"durationMs\": 600000, \"resourceRole\": \"Контролёр\",\n"
  <> "      \"costPerHour\": 1800 },\n"
  <> "    { \"id\": \"finish\", \"type\": \"endEvent\" }\n"
  <> "  ],\n"
  <> "  \"flows\": [\n"
  <> "    { \"id\": \"f1\", \"sourceId\": \"start\", \"targetId\": \"soglasovanie\" },\n"
  <> "    { \"id\": \"f2\", \"sourceId\": \"soglasovanie\", \"targetId\": \"proverka\" },\n"
  <> "    { \"id\": \"f3\", \"sourceId\": \"proverka\", \"targetId\": \"finish\" }\n"
  <> "  ],\n"
  <> "  \"slaTargetMs\": 2700000,\n"
  <> "  \"resourceRoles\": [\n"
  <> "    { \"name\": \"Согласующий\", \"capacity\": 1, \"queuePolicy\": \"fifo\" },\n"
  <> "    { \"name\": \"Контролёр\", \"capacity\": 2, \"queuePolicy\": \"fifo\" }\n"
  <> "  ]\n"
  <> "}\n"

/// Числа из WASM приходят и целыми, и вещественными — принимаем оба вида.
fn number_decoder() -> decode.Decoder(Float) {
  decode.one_of(decode.float, [decode.map(decode.int, int.to_float)])
}

fn issue_decoder() -> decode.Decoder(Issue) {
  use severity <- decode.field("severity", decode.string)
  use code <- decode.field("code", decode.string)
  use message <- decode.field("message", decode.string)
  use element_id <- decode.optional_field(
    "elementId",
    None,
    decode.optional(decode.string),
  )
  decode.success(Issue(
    severity: severity,
    code: code,
    message: message,
    element_id: element_id,
  ))
}

pub fn validation_decoder() -> decode.Decoder(Validation) {
  use valid <- decode.field("valid", decode.bool)
  use issues <- decode.field("issues", decode.list(issue_decoder()))
  decode.success(Validation(valid: valid, issues: issues))
}

fn role_load_decoder() -> decode.Decoder(RoleLoad) {
  use role <- decode.field("role", decode.string)
  use capacity <- decode.field("capacity", decode.int)
  use workload <- decode.field("meanWorkloadMs", number_decoder())
  use waiting <- decode.field("meanWaitingMs", number_decoder())
  use utilization <- decode.field("utilization", number_decoder())
  decode.success(RoleLoad(
    role: role,
    capacity: capacity,
    mean_workload_ms: workload,
    mean_waiting_ms: waiting,
    utilization: utilization,
  ))
}

pub fn simulation_decoder() -> decode.Decoder(Simulation) {
  use completed_runs <- decode.field("completedRuns", decode.int)
  use min_duration <- decode.field("minDurationMs", number_decoder())
  use mean_duration <- decode.field("meanDurationMs", number_decoder())
  use p50 <- decode.field("p50DurationMs", number_decoder())
  use p90 <- decode.field("p90DurationMs", number_decoder())
  use p95 <- decode.field("p95DurationMs", number_decoder())
  use mean_cost <- decode.field("meanCost", number_decoder())
  use role_loads <- decode.field(
    "roleUtilization",
    decode.list(role_load_decoder()),
  )
  use on_time_rate <- decode.optional_field(
    "onTimeRate",
    None,
    decode.optional(number_decoder()),
  )
  decode.success(Simulation(
    completed_runs: completed_runs,
    min_duration_ms: min_duration,
    mean_duration_ms: mean_duration,
    p50_duration_ms: p50,
    p90_duration_ms: p90,
    p95_duration_ms: p95,
    mean_cost: mean_cost,
    role_loads: role_loads,
    on_time_rate: on_time_rate,
  ))
}

/// Общий разбор обёртки FFI: «ok:…» / «error:…». Технический префикс никогда
/// не попадает в интерфейс — вместо него подставляется русский текст.
pub fn unwrap_ffi(
  result: String,
  error_text: String,
) -> Result(String, String) {
  case result {
    "ok:" <> body -> Ok(body)
    _ -> Error(error_text)
  }
}

pub fn parse_validation(result: String) -> Result(RouteValidation, String) {
  use body <- result.try(unwrap_ffi(result, validation_error))
  case json.parse(body, validation_decoder()) {
    Error(_) -> Error(validation_error)
    Ok(validation) ->
      case validation.valid {
        True -> Ok(RouteValidation(validation_ok, []))
        False ->
          Ok(RouteValidation(
            validation_problems,
            list.map(validation.issues, issue_text),
          ))
      }
  }
}

pub fn parse_simulation(result: String) -> Result(Simulation, String) {
  use body <- result.try(unwrap_ffi(result, simulation_error))
  result.map_error(json.parse(body, simulation_decoder()), fn(_) {
    simulation_error
  })
}

pub fn parse_imported_model(result: String) -> Result(String, String) {
  case result {
    "ok:" <> body -> Ok(body)
    _ -> Error(import_bad_file)
  }
}

pub fn export_note(result: String) -> String {
  case result {
    "ok:" <> _ -> export_ok
    _ -> export_error
  }
}

/// Код ошибки движка заменяется понятной формулировкой: в ответе WASM
/// встречаются служебные сообщения на английском, их в интерфейс не пускаем.
pub fn issue_text(issue: Issue) -> String {
  let base = case issue.code {
    "model-json-invalid" ->
      "Не удалось разобрать описание маршрута. Проверьте синтаксис и обязательные разделы схемы."
    "start-event-missing" -> "Добавьте стартовое событие маршрута."
    "start-event-has-no-outgoing" ->
      "У стартового события нет исходящего потока."
    "start-event-has-incoming" ->
      "У стартового события не должно быть входящих потоков."
    "end-event-has-no-incoming" -> "У конечного события нет входящего потока."
    "end-event-has-outgoing" ->
      "У конечного события не должно быть исходящих потоков."
    "task-has-no-outgoing" -> "У задачи нет исходящего потока."
    "flow-source-missing" -> "У потока не указан источник."
    "target-missing" -> "У потока не указан получатель."
    "flow-id-empty" -> "У потока пустой идентификатор."
    "node-id-empty" -> "У узла пустой идентификатор."
    "flow-id-duplicate" -> "В маршруте повторяется идентификатор потока."
    "node-id-duplicate" -> "В маршруте повторяется идентификатор узла."
    "node-unreachable" -> "Некоторые узлы недостижимы из стартового события."
    "gateway-not-splitting" -> "Шлюз не разделяет потоки."
    "gateway-not-joining" -> "Шлюз не объединяет потоки."
    "default-flow-non-xor" ->
      "Поток по умолчанию допустим только для шлюза «исключающее ИЛИ»."
    "xor-multiple-default-flows" -> "У шлюза несколько потоков по умолчанию."
    "xor-probability-invalid" -> "Вероятность ветви шлюза задана неверно."
    "xor-probability-sum" ->
      "Сумма вероятностей ветвей шлюза должна равняться единице."
    "or-gateway-unsupported" ->
      "Шлюз «или» не поддерживается движком маршрутов."
    "duration-range-invalid" -> "Диапазон длительности задачи задан неверно."
    "duration-mode-invalid" ->
      "Наиболее вероятная длительность должна лежать в заданном диапазоне."
    "cost-per-hour-invalid" -> "Стоимость часа работы указана неверно."
    "resource-capacity-invalid" ->
      "Пропускная способность роли указана неверно."
    "calendar-range-invalid" -> "Рабочий интервал календаря задан неверно."
    "calendar-range-incomplete" ->
      "Рабочий интервал календаря указан не полностью."
    "simulation-instances-invalid" ->
      "Число параллельных экземпляров процесса задано неверно."
    "arrival-interval-invalid" -> "Интервал поступления задач задан неверно."
    "arrival-classes-invalid" -> "Классы поступления задач заданы неверно."
    "model-too-large" -> "Схема маршрута слишком большая."
    "deadlock" -> "В маршруте обнаружена взаимоблокировка."
    "cross-device" -> "Поток пересекает границу дорожки."
    _ -> "Проверьте структуру маршрута."
  }

  case issue.element_id {
    Some(id) -> base <> " Элемент: " <> id
    None -> base
  }
}

/// Ресурс с наибольшей загрузкой и есть узкое место маршрута.
pub fn bottleneck(simulation: Simulation) -> Option(RoleLoad) {
  list.fold(
    simulation.role_loads,
    None,
    fn(best: Option(RoleLoad), load: RoleLoad) {
      case best {
        None -> Some(load)
        Some(current) ->
          case load.utilization >. current.utilization {
            True -> Some(load)
            False -> Some(current)
          }
      }
    },
  )
}

/// Начальное значение сохраняет ведущие нули: для движка это разные исходы.
pub fn validate_seed(raw: String) -> Result(String, String) {
  let seed = string.trim(raw)
  case seed {
    "" -> Error(seed_error)
    value ->
      case
        list.all(string.to_graphemes(value), fn(char) {
          int.parse(char) != Error(Nil)
        })
      {
        True -> Ok(value)
        False -> Error(seed_error)
      }
  }
}

pub fn parse_runs(raw: String) -> Result(Int, String) {
  case int.parse(string.trim(raw)) {
    Ok(value) if value >= 1 && value <= 10_000 -> Ok(value)
    _ -> Error(runs_error)
  }
}

fn decimal(value: Float, digits: Int) -> String {
  let factor = case digits {
    0 -> 1
    1 -> 10
    _ -> 100
  }
  let scaled = float.round(value *. int.to_float(factor))

  case digits {
    0 -> int.to_string(scaled)
    _ -> {
      let whole = scaled / factor
      let fraction = scaled % factor
      case fraction == 0 {
        True -> int.to_string(whole)
        False -> int.to_string(whole) <> "," <> pad_fraction(fraction, digits)
      }
    }
  }
}

fn pad_fraction(fraction: Int, digits: Int) -> String {
  case digits {
    1 -> int.to_string(fraction)
    _ if fraction < 10 -> "0" <> int.to_string(fraction)
    _ -> int.to_string(fraction)
  }
}

/// Длительность в понятных единицах: миллисекунды, секунды, минуты, часы.
pub fn format_duration(ms: Float) -> String {
  case ms {
    value if value <. 1000.0 -> decimal(value, 0) <> " мс"
    value if value <. 60_000.0 -> decimal(value /. 1000.0, 1) <> " с"
    value if value <. 3_600_000.0 -> decimal(value /. 60_000.0, 1) <> " мин"
    value -> decimal(value /. 3_600_000.0, 1) <> " ч"
  }
}

pub fn format_percent(rate: Float) -> String {
  decimal(rate *. 100.0, 1) <> " %"
}

pub fn on_time_text(rate: Option(Float)) -> String {
  case rate {
    None -> no_sla
    Some(value) -> format_percent(value)
  }
}

pub fn format_rubles(value: Float) -> String {
  let rounded = float.round(value)
  case rounded < 0 {
    True -> "-" <> group_thousands(int.to_string(0 - rounded)) <> " ₽"
    False -> group_thousands(int.to_string(rounded)) <> " ₽"
  }
}

fn group_thousands(digits: String) -> String {
  let first = string.length(digits) % 3
  let head = string.slice(digits, 0, first)
  let tail = string.slice(digits, first, string.length(digits))
  let chunks = chunk3(tail)

  case chunks {
    [] -> head
    _ ->
      case first {
        0 -> string.join(chunks, " ")
        _ -> head <> " " <> string.join(chunks, " ")
      }
  }
}

fn chunk3(digits: String) -> List(String) {
  case string.length(digits) >= 3 {
    True -> [
      string.slice(digits, 0, 3),
      ..chunk3(string.slice(digits, 3, string.length(digits)))
    ]
    False ->
      case digits {
        "" -> []
        other -> [other]
      }
  }
}

/// Все тексты нового экрана: используется локализационной проверкой.
pub fn ui_texts() -> List(String) {
  [
    screen_title,
    screen_hint,
    primary_action,
    import_action,
    export_action,
    model_label,
    model_hint,
    seed_label,
    runs_label,
    validation_heading,
    simulation_heading,
    label_min,
    label_mean,
    label_p50,
    label_p90,
    label_p95,
    label_on_time,
    label_mean_cost,
    no_sla,
    bottleneck_none,
    bottleneck_prefix,
    export_ok,
    export_error,
    import_ok,
    completed_runs_label,
    load_label,
    wait_label,
    import_error,
    validation_ok,
    validation_problems,
    validation_error,
    import_bad_file,
    simulation_error,
    seed_error,
    runs_error,
  ]
}
