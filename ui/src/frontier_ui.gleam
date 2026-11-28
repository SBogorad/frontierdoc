//// FrontierDoc — нативный Lustre-клиент (СЭД и моделирование процессов).
////
//// MVU-архитектура: Model → update(Message) → view(Model).
//// Бизнес-правила живут в ядре Gleam на сервере; клиент только показывает
//// очередь решений и отправляет команды.

import api
import board_core
import bundle
import gleam/int
import gleam/json
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string
import keys
import layout
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/svg
import lustre/event
import network
import routes
import sse
import upload

// Настройки синхронизации задаются на устройстве; токен не логируется.
@external(javascript, "./sync_ffi.mjs", "configure")
fn js_configure_sync(url: String, token: String) -> Bool

@external(javascript, "./sync_ffi.mjs", "current_url")
fn js_sync_url() -> String

@external(javascript, "./sync_ffi.mjs", "status")
fn js_sync_status() -> String

// ─── Model ───────────────────────────────────────────────────────────────────

/// Пресеты формы: 1 клик для проверки документов 32 фронтиров.
pub type Preset {
  ValidContract
  SlopTest
  LimitTest
}

/// Экраны клиента. Каждый — отдельная рабочая область.
pub type Screen {
  Tasks
  Meetings
  Vacations
  Routes
  Sync
}

/// Отдельный идентификатор пункта левого навигационного дерева.
/// Несколько пунктов ведут на один экран, но подсвечиваться должен только
/// тот, который пользователь выбрал.
pub type RailItem {
  RailDocuments
  RailRoutes
  RailMeetings
  RailPending
  RailVacations
  RailQuarantine
  RailSyncToken
  RailCapsules
  /// Реестр документов: полный список, а не только требующие решения.
  RailRegistry
}

/// Роли по умолчанию для автономного режима и неполного ответа сервера.
const default_roles: List(#(String, String)) = [
  #("caesar", "Руководитель"),
  #("gallia", "Руководитель подразделения"),
  #("hispania", "Координатор"),
  #("britannia", "Специалист"),
  #("admin", "Администратор системы"),
]

pub type Model {
  Model(
    documents: List(api.Document),
    meeting: Option(api.Meeting),
    vacations: Option(api.Vacations),
    roles: List(#(String, String)),
    role_id: String,
    selected: Option(String),
    screen: Screen,
    rail_item: RailItem,
    loading: Bool,
    error: Option(String),
    action_result: Option(String),
    last_action: Option(String),
    sse_status: sse.Status,
    form_open: Bool,
    form_title: String,
    form_amount: String,
    form_unit: String,
    form_actor: String,
    form_body: String,
    form_result: Option(api.DispatchResult),
    vac_start: String,
    vac_end: String,
    vac_deputy: String,
    vac_result: Option(api.VacationDecision),
    meeting_id: String,
    meeting_confirmed: String,
    meeting_required: String,
    meeting_result: Option(api.MeetingDecision),
    meeting_minutes: String,
    meeting_grades: String,
    meeting_preflight: Option(api.MeetingPreflight),
    storage_adapter: String,
    attachments: List(api.Attachment),
    audit_events: List(api.AuditEvent),
    help_open: Bool,
    /// Мобильная панель дерева: открыта ли она поверх контента (<= 768 px).
    rail_open: Bool,
    /// Раскрытые ветки дерева (ключи: docs, processes, assistants, control).
    rail_groups: List(String),
    /// Строка поиска по разделам дерева.
    rail_filter: String,
    chain_verified: Int,
    offline: Bool,
    import_note: Option(String),
    route_model: String,
    route_seed: String,
    route_runs: String,
    route_validation: Option(routes.RouteValidation),
    route_simulation: Option(routes.Simulation),
    route_note: Option(String),
    sync_url: String,
    sync_token: String,
    sync_note: Option(String),
  )
}

pub type Message {
  GotState(Result(api.State, api.ApiError))
  GotMeeting(Result(api.Meeting, api.ApiError))
  GotVacations(Result(api.Vacations, api.ApiError))
  GoTo(Screen)
  GoToRail(RailItem)
  SseFrame(String)
  SseStatus(String)
  ToggleForm
  SetTitle(String)
  SetAmount(String)
  SetUnit(String)
  SetActor(String)
  SetBody(String)
  SubmitDocument
  GotCreate(Result(api.DispatchResult, api.ApiError))
  SetVacStart(String)
  SetVacEnd(String)
  SetVacDeputy(String)
  SubmitVacation
  GotVacation(Result(api.VacationDecision, api.ApiError))
  SetMeetingId(String)
  SetMeetingConfirmed(String)
  SetMeetingRequired(String)
  SubmitMeeting
  GotMeetingCreated(Result(api.MeetingDecision, api.ApiError))
  SetMeetingMinutes(String)
  SetMeetingGrades(String)
  PreflightMeeting
  GotMeetingPreflight(Result(api.MeetingPreflight, api.ApiError))
  ApplyPreset(Preset)
  ResetDemo
  GotReset(Result(String, api.ApiError))
  GotAttachments(Result(List(api.Attachment), api.ApiError))
  LoadAttachments(String)
  Key(String)
  ToggleHelp
  /// Открыть/закрыть мобильную панель дерева.
  ToggleRail
  /// Закрыть мобильную панель дерева (выбор пункта, Esc).
  CloseRail
  /// Переключить ветку дерева (идемпотентно: клик по заголовку раскрывает/сворачивает).
  ToggleRailGroup(String)
  /// Поиск по разделам дерева.
  SetRailFilter(String)
  AttachFile(String)
  GotUpload(String)
  Reload
  SelectDocument(String)
  CloseDecision
  Decide(doc_id: String, decision: String)
  GotAction(Result(String, api.ApiError))
  SwitchRole(String)
  NetworkOffline
  NetworkOnline
  ExportBundle
  ImportBundle
  GotBundle(String)
  SetRouteModel(String)
  SetRouteSeed(String)
  SetRouteRuns(String)
  RouteSimulate
  GotRouteValidation(String, String, Int)
  GotRouteSimulation(String)
  RouteImport
  RouteExport
  GotRouteImport(String)
  GotRouteExport(String)
  SetSyncUrl(String)
  SetSyncToken(String)
  SaveSyncSettings
  RefreshSyncStatus
}

// ─── Init / update ───────────────────────────────────────────────────────────

fn init(_) -> #(Model, Effect(Message)) {
  let model =
    Model(
      documents: [],
      meeting: None,
      vacations: None,
      roles: default_roles,
      role_id: "caesar",
      selected: None,
      screen: Tasks,
      rail_item: RailDocuments,
      loading: True,
      error: None,
      action_result: None,
      last_action: None,
      sse_status: sse.Disconnected,
      form_open: False,
      form_title: "",
      form_amount: "150000",
      form_unit: "caesar",
      form_actor: "human",
      form_body: "",
      form_result: None,
      vac_start: "20",
      vac_end: "30",
      vac_deputy: "Соколов Д. М.",
      vac_result: None,
      meeting_id: "СВ-2026-001",
      meeting_confirmed: "5",
      meeting_required: "4",
      meeting_result: None,
      meeting_minutes: "30",
      meeting_grades: "G-16,G-14,G-13",
      meeting_preflight: None,
      storage_adapter: "ETS",
      attachments: [],
      audit_events: [],
      help_open: False,
      rail_open: False,
      rail_groups: ["docs", "processes"],
      rail_filter: "",
      chain_verified: 0,
      offline: False,
      import_note: None,
      route_model: routes.demo_model_json,
      route_seed: routes.default_seed,
      route_runs: routes.default_runs,
      route_validation: None,
      route_simulation: None,
      route_note: None,
      sync_url: js_sync_url(),
      sync_token: "",
      sync_note: None,
    )

  #(
    model |> apply_url_state(),
    effect.batch([
      api.load_state(GotState),
      api.load_meeting(GotMeeting),
      api.load_vacations(GotVacations),
      subscribe_sse(),
      init_keys(),
      init_layout(),
      init_network(),
    ]),
  )
}

/// Открывает нужный экран по параметрам адресной строки (для автотестов):
/// ?screen=meetings|vacations, ?form=1 — дровер, ?open=<doc_id> — карточка.
fn apply_url_state(model: Model) -> Model {
  let screen = sse.query("screen")
  let form = sse.query("form")
  let open_doc = sse.query("open")

  let with_screen = case screen {
    "meetings" -> Model(..model, screen: Meetings)
    "vacations" -> Model(..model, screen: Vacations)
    "routes" -> Model(..model, screen: Routes)
    "sync" -> Model(..model, screen: Sync)
    _ -> model
  }

  let with_form = case form {
    "1" -> Model(..with_screen, form_open: True)
    _ -> with_screen
  }

  case open_doc {
    "" -> with_form
    id -> Model(..with_form, selected: Some(id))
  }
}

/// Глобальные горячие клавиши.
fn init_keys() -> Effect(Message) {
  effect.from(fn(dispatch) { keys.install(fn(raw) { dispatch(Key(raw)) }) })
}

/// Перетаскиваемые разделители панелей.
fn init_layout() -> Effect(Message) {
  effect.from(fn(_dispatch) { layout.init_splitters() })
}

/// Сетевой статус: бейдж Offline без новых кнопок в шапке.
fn init_network() -> Effect(Message) {
  effect.from(fn(dispatch) {
    network.init(fn() { dispatch(NetworkOffline) }, fn() {
      dispatch(NetworkOnline)
    })
  })
}

/// Подписка на живой поток SSE: кадр обновляет состояние без перезагрузки.
fn subscribe_sse() -> Effect(Message) {
  effect.from(fn(dispatch) {
    // ?nosse=1 — снимок DOM без живого потока (headless-тесты не завершают
    // загрузку, пока держится SSE-соединение).
    case sse.disabled() {
      True -> Nil
      False ->
        sse.connect(
          // Конечная серия кадров: EventSource переподключится сам,
          // а headless-браузер успевает отрисовать страницу.
          sse.stream_url(False),
          fn(payload) { dispatch(SseFrame(payload)) },
          fn(status) { dispatch(SseStatus(status)) },
        )
    }
  })
}

fn update(model: Model, msg: Message) -> #(Model, Effect(Message)) {
  case msg {
    GotState(Ok(state)) -> #(
      Model(
        ..model,
        storage_adapter: state.storage_adapter,
        documents: state.documents,
        roles: effective_roles(state.roles),
        audit_events: state.audit_events,
        chain_verified: state.chain_verified,
        loading: False,
        error: None,
        offline: model.offline,
      ),
      effect.none(),
    )

    GotState(Error(err)) -> #(
      Model(
        ..model,
        loading: False,
        documents: case err, model.documents {
          api.NetworkError, [] -> offline_demo_documents()
          _, docs -> docs
        },
        error: case err {
          api.NetworkError -> None
          _ -> Some(error_text(err))
        },
        action_result: case err {
          api.NetworkError ->
            Some("Автономный режим: показан демонстрационный набор документов")
          _ -> model.action_result
        },
        offline: case err {
          api.NetworkError -> True
          _ -> model.offline
        },
      ),
      effect.none(),
    )

    GotMeeting(Ok(meeting)) -> #(
      Model(..model, meeting: Some(meeting)),
      effect.none(),
    )

    GotMeeting(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    GotVacations(Ok(vacations)) -> #(
      Model(..model, vacations: Some(vacations)),
      effect.none(),
    )

    GotVacations(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    NetworkOffline -> #(Model(..model, offline: True), effect.none())

    NetworkOnline -> #(Model(..model, offline: False), effect.none())

    ExportBundle -> #(
      model,
      effect.from(fn(dispatch) {
        let state =
          api.State(
            documents: model.documents,
            roles: model.roles,
            chain_verified: model.chain_verified,
            storage_adapter: model.storage_adapter,
            audit_events: model.audit_events,
          )
        bundle.export_bundle(api.encode_state(state), fn(result) {
          dispatch(GotBundle(result))
        })
      }),
    )

    ImportBundle -> #(
      model,
      effect.from(fn(dispatch) {
        bundle.import_bundle(fn(result) { dispatch(GotBundle(result)) })
      }),
    )

    GotBundle(result) -> handle_bundle(model, result)

    SetRouteModel(value) -> #(Model(..model, route_model: value), effect.none())

    SetRouteSeed(value) -> #(Model(..model, route_seed: value), effect.none())

    SetRouteRuns(value) -> #(Model(..model, route_runs: value), effect.none())

    RouteSimulate -> start_route_simulation(model)

    GotRouteValidation(result, seed, runs) ->
      handle_route_validation(model, result, seed, runs)

    GotRouteSimulation(result) ->
      case routes.parse_simulation(result) {
        Error(text) -> route_error(model, text)
        Ok(simulation) -> #(
          Model(..model, route_simulation: Some(simulation), route_note: None),
          effect.none(),
        )
      }

    RouteImport -> #(
      model,
      effect.from(fn(dispatch) {
        board_core.import_bpmn_xml(fn(result) {
          dispatch(GotRouteImport(result))
        })
      }),
    )

    RouteExport -> #(
      model,
      effect.from(fn(dispatch) {
        board_core.export_bpmn_xml(
          model.route_model,
          routes.export_file_name,
          fn(result) { dispatch(GotRouteExport(result)) },
        )
      }),
    )

    GotRouteImport(result) -> handle_route_import(model, result)

    GotRouteExport(result) -> #(
      Model(..model, route_note: Some(routes.export_note(result))),
      effect.none(),
    )

    SetSyncUrl(value) -> #(Model(..model, sync_url: value), effect.none())

    SetSyncToken(value) -> #(Model(..model, sync_token: value), effect.none())

    SaveSyncSettings -> {
      let url = string.trim(model.sync_url)
      let token = string.trim(model.sync_token)
      let saved = js_configure_sync(url, token)
      let note = case saved {
        True ->
          "Настройки сохранены на этом устройстве. Очередь отправляется при появлении сети; токен не отображается."
        False ->
          "Некорректный адрес: нужен http(s) URL. Синхронизация осталась выключенной."
      }
      #(
        Model(..model, sync_url: url, sync_token: "", sync_note: Some(note)),
        effect.none(),
      )
    }

    RefreshSyncStatus -> #(
      Model(..model, sync_note: Some(js_sync_status())),
      effect.none(),
    )

    Reload -> #(
      Model(..model, loading: True, action_result: None),
      effect.batch([
        api.load_state(GotState),
        api.load_meeting(GotMeeting),
        api.load_vacations(GotVacations),
      ]),
    )

    SelectDocument(id) -> #(Model(..model, selected: Some(id)), effect.none())

    CloseDecision -> #(Model(..model, selected: None), effect.none())

    Decide(doc_id, decision) -> #(
      Model(..model, last_action: Some(doc_id)),
      api.acknowledge(doc_id, model.role_id, decision, GotAction),
    )

    GotAction(Ok(text)) -> #(
      Model(
        ..model,
        action_result: Some(text),
        last_action: None,
        loading: True,
      ),
      api.load_state(GotState),
    )

    GotAction(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    // Смена роли не закрывает карточку: правый селектор должен сразу
    // показать выбранную роль и её понятное название.
    SwitchRole(role_id) -> #(Model(..model, role_id: role_id), effect.none())

    GoTo(screen) -> #(
      Model(
        ..model,
        screen: screen,
        rail_item: default_rail_item(screen),
        selected: None,
        sync_note: case screen {
          Sync -> Some(js_sync_status())
          _ -> model.sync_note
        },
      ),
      effect.none(),
    )

    GoToRail(item) -> #(
      Model(
        ..model,
        screen: rail_screen(item),
        rail_item: item,
        selected: None,
        rail_open: False,
        sync_note: case rail_screen(item) {
          Sync -> Some(js_sync_status())
          _ -> model.sync_note
        },
      ),
      effect.none(),
    )

    // Кадр SSE: обновляем состояние из API без перезагрузки страницы.
    SseFrame(_payload) -> #(
      model,
      effect.batch([
        api.load_state(GotState),
        api.load_meeting(GotMeeting),
        api.load_vacations(GotVacations),
      ]),
    )

    SseStatus(raw) -> #(
      Model(..model, sse_status: sse.status_from_string(raw)),
      effect.none(),
    )

    ToggleForm -> #(
      Model(..model, form_open: !model.form_open, form_result: None),
      effect.none(),
    )

    SetTitle(v) -> #(Model(..model, form_title: v), effect.none())

    SetAmount(v) -> #(Model(..model, form_amount: v), effect.none())

    SetUnit(v) -> #(Model(..model, form_unit: v), effect.none())

    SetActor(v) -> #(Model(..model, form_actor: v), effect.none())

    SetBody(v) -> #(Model(..model, form_body: v), effect.none())

    SubmitDocument -> #(
      Model(..model, form_result: None),
      api.create_document(
        model.form_title,
        model.form_unit,
        parse_amount(model.form_amount),
        model.form_body,
        model.form_actor,
        GotCreate,
      ),
    )

    GotCreate(Ok(result)) -> #(
      Model(..model, form_result: Some(result), loading: True),
      api.load_state(GotState),
    )

    GotCreate(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    SetVacStart(v) -> #(Model(..model, vac_start: v), effect.none())

    SetVacEnd(v) -> #(Model(..model, vac_end: v), effect.none())

    SetVacDeputy(v) -> #(Model(..model, vac_deputy: v), effect.none())

    SubmitVacation -> #(
      Model(..model, vac_result: None),
      api.request_vacation(
        "EMP-001",
        parse_amount(model.vac_start),
        parse_amount(model.vac_end),
        model.vac_deputy,
        GotVacation,
      ),
    )

    GotVacation(Ok(decision)) -> #(
      Model(..model, vac_result: Some(decision)),
      api.load_vacations(GotVacations),
    )

    GotVacation(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    SetMeetingId(v) -> #(Model(..model, meeting_id: v), effect.none())

    SetMeetingConfirmed(v) -> #(
      Model(..model, meeting_confirmed: v),
      effect.none(),
    )

    SetMeetingRequired(v) -> #(
      Model(..model, meeting_required: v),
      effect.none(),
    )

    SubmitMeeting -> #(
      Model(..model, meeting_result: None),
      api.create_meeting(
        model.meeting_id,
        parse_amount(model.meeting_confirmed),
        parse_amount(model.meeting_required),
        GotMeetingCreated,
      ),
    )

    GotMeetingCreated(Ok(decision)) -> #(
      Model(..model, meeting_result: Some(decision)),
      api.load_meeting(GotMeeting),
    )

    GotMeetingCreated(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    SetMeetingMinutes(v) -> #(Model(..model, meeting_minutes: v), effect.none())

    SetMeetingGrades(v) -> #(Model(..model, meeting_grades: v), effect.none())

    PreflightMeeting ->
      case int.parse(string.trim(model.meeting_minutes)) {
        Ok(minutes) if minutes >= 1 && minutes <= 480 -> #(
          Model(..model, meeting_preflight: None),
          api.preflight_meeting(
            model.meeting_id,
            int.parse(string.trim(model.meeting_confirmed))
              |> result.unwrap(0),
            int.parse(string.trim(model.meeting_required))
              |> result.unwrap(0),
            minutes,
            model.meeting_grades,
            GotMeetingPreflight,
          ),
        )
        _ -> #(
          Model(..model, error: Some("Длительность: от 1 до 480 минут.")),
          effect.none(),
        )
      }

    GotMeetingPreflight(Ok(decision)) -> #(
      Model(..model, meeting_preflight: Some(decision)),
      effect.none(),
    )

    GotMeetingPreflight(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    // Пресеты: 1 клик — форма заполнена, проверка запускается вручную.
    ApplyPreset(preset) -> #(
      apply_preset(Model(..model, form_open: True), preset),
      effect.none(),
    )

    ResetDemo -> #(model, api.reset_demo(GotReset))

    GotReset(Ok(_)) -> #(
      Model(..model, form_result: None, attachments: []),
      effect.batch([api.load_state(GotState), api.load_vacations(GotVacations)]),
    )

    GotReset(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    LoadAttachments(doc_id) -> #(
      model,
      api.load_attachments(doc_id, GotAttachments),
    )

    GotAttachments(Ok(items)) -> #(
      Model(..model, attachments: items),
      effect.none(),
    )

    GotAttachments(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    // ─── Горячие клавиши ───
    Key(raw) -> handle_key(model, raw)

    ToggleHelp -> #(Model(..model, help_open: !model.help_open), effect.none())

    ToggleRail -> #(Model(..model, rail_open: !model.rail_open), effect.none())

    CloseRail -> #(Model(..model, rail_open: False), effect.none())

    ToggleRailGroup(key) -> #(
      Model(..model, rail_groups: toggle_group(model.rail_groups, key)),
      effect.none(),
    )

    SetRailFilter(value) -> #(Model(..model, rail_filter: value), effect.none())

    AttachFile(doc_id) -> #(
      model,
      effect.from(fn(dispatch) {
        upload.pick_and_upload(doc_id, fn(result) {
          dispatch(GotUpload(result))
        })
      }),
    )

    GotUpload(_result) -> #(
      model,
      api.load_attachments(current_doc_id(model), GotAttachments),
    )
  }
}

/// Общая реакция на неверный ввод или ошибку локального движка: технические
/// детали FFI наружу не выходят, пользователь видит русское сообщение.
fn route_error(model: Model, text: String) -> #(Model, Effect(Message)) {
  #(
    Model(
      ..model,
      route_validation: None,
      route_simulation: None,
      route_note: Some(text),
    ),
    effect.none(),
  )
}

fn start_route_simulation(model: Model) -> #(Model, Effect(Message)) {
  case routes.validate_seed(model.route_seed) {
    Error(text) -> route_error(model, text)
    Ok(seed) ->
      case routes.parse_runs(model.route_runs) {
        Error(text) -> route_error(model, text)
        Ok(runs) -> #(
          Model(
            ..model,
            route_validation: None,
            route_simulation: None,
            route_note: None,
          ),
          effect.from(fn(dispatch) {
            board_core.validate_bpmn(model.route_model, fn(result) {
              dispatch(GotRouteValidation(result, seed, runs))
            })
          }),
        )
      }
  }
}

/// Сначала структура маршрута, затем моделирование: при ошибках структуры
/// симулятор не запускается, а список замечаний показывается пользователю.
fn handle_route_validation(
  model: Model,
  result: String,
  seed: String,
  runs: Int,
) -> #(Model, Effect(Message)) {
  case routes.parse_validation(result) {
    Error(text) -> route_error(model, text)
    Ok(report) ->
      case report.issues {
        [] -> #(
          Model(..model, route_validation: Some(report), route_note: None),
          effect.from(fn(dispatch) {
            board_core.simulate_bpmn_seed_string(
              model.route_model,
              seed,
              runs,
              fn(result) { dispatch(GotRouteSimulation(result)) },
            )
          }),
        )
        _ -> #(
          Model(
            ..model,
            route_validation: Some(report),
            route_simulation: None,
            route_note: None,
          ),
          effect.none(),
        )
      }
  }
}

fn handle_route_import(
  model: Model,
  result: String,
) -> #(Model, Effect(Message)) {
  case result {
    text if text == routes.cancelled -> #(model, effect.none())
    _ ->
      case routes.parse_imported_model(result) {
        Ok(model_json) -> #(
          Model(
            ..model,
            route_model: model_json,
            route_validation: None,
            route_simulation: None,
            route_note: Some(routes.import_ok),
          ),
          effect.none(),
        )
        Error(text) -> #(Model(..model, route_note: Some(text)), effect.none())
      }
  }
}

fn current_doc_id(model: Model) -> String {
  case model.selected {
    Some(id) -> id
    None -> ""
  }
}

/// Разбор ответа FFI капсулы: экспорт (ok:shared:|ok:downloaded:|ok:hash),
/// импорт (ok:{...json...}), отмена, Fail-Closed (BAD_BUNDLE_HASH) и ошибки.
fn handle_bundle(model: Model, result: String) -> #(Model, Effect(Message)) {
  case result {
    "cancelled" -> #(model, effect.none())

    "BAD_BUNDLE_HASH" -> #(
      Model(..model, import_note: Some("BAD_BUNDLE_HASH — капсула отклонена")),
      effect.none(),
    )

    _ ->
      case result {
        "ok:" <> rest ->
          case rest {
            "{" <> _ -> import_state(model, rest)
            _ -> #(
              Model(
                ..model,
                import_note: Some("Капсула экспортирована: " <> rest),
              ),
              effect.none(),
            )
          }

        "BAD_BUNDLE_FORMAT" <> _ -> #(
          Model(
            ..model,
            import_note: Some("BAD_BUNDLE_FORMAT — неверный формат капсулы"),
          ),
          effect.none(),
        )

        "error:" <> detail -> #(
          Model(..model, import_note: Some("Ошибка капсулы: " <> detail)),
          effect.none(),
        )

        _ -> #(model, effect.none())
      }
  }
}

/// Дедупликация по doc_id и подгрузка событий из капсулы в локальный вид.
fn import_state(model: Model, json_text: String) -> #(Model, Effect(Message)) {
  case json.parse(from: json_text, using: api.decode_state()) {
    Error(_) -> #(
      Model(
        ..model,
        import_note: Some("BAD_BUNDLE_FORMAT — капсула не разобрана"),
      ),
      effect.none(),
    )
    Ok(state) -> {
      let known = list.map(model.documents, fn(d) { d.id })
      let fresh =
        state.documents
        |> list.filter(fn(d) { !list.contains(known, d.id) })
      #(
        Model(
          ..model,
          documents: list.append(model.documents, fresh),
          audit_events: list.append(model.audit_events, state.audit_events),
          import_note: Some(
            "Импортировано из капсулы: "
            <> int.to_string(list.length(fresh))
            <> " новых документа",
          ),
        ),
        effect.none(),
      )
    }
  }
}

/// Клавиатурная навигация: очередь, разделы, форма, основное действие.
fn handle_key(model: Model, raw: String) -> #(Model, Effect(Message)) {
  case keys.action_of(raw) {
    Error(_) -> #(model, effect.none())

    Ok(keys.Palette) -> #(
      Model(..model, help_open: !model.help_open),
      effect.none(),
    )

    Ok(keys.Help) -> #(Model(..model, help_open: True), effect.none())

    Ok(keys.EscapePressed) ->
      case model.help_open {
        True -> #(Model(..model, help_open: False), effect.none())
        False ->
          case model.rail_open {
            True -> #(Model(..model, rail_open: False), effect.none())
            False ->
              case model.form_open {
                True -> #(Model(..model, form_open: False), effect.none())
                False -> #(Model(..model, selected: None), effect.none())
              }
          }
      }

    Ok(keys.Section(1)) -> #(
      Model(
        ..model,
        screen: Tasks,
        rail_item: RailDocuments,
        selected: None,
        rail_open: False,
      ),
      effect.none(),
    )

    Ok(keys.Section(_)) -> #(
      Model(
        ..model,
        screen: Meetings,
        rail_item: RailMeetings,
        selected: None,
        rail_open: False,
      ),
      effect.none(),
    )

    Ok(keys.NewDocument) -> #(
      Model(..model, form_open: True, form_result: None),
      effect.none(),
    )

    Ok(keys.NextItem) -> #(
      Model(..model, selected: Some(step_selection(model, 1))),
      effect.none(),
    )

    Ok(keys.PrevItem) -> #(
      Model(..model, selected: Some(step_selection(model, -1))),
      effect.none(),
    )

    Ok(keys.OpenItem) ->
      case model.selected {
        Some(id) -> #(Model(..model, selected: Some(id)), effect.none())
        None -> #(
          Model(..model, selected: Some(first_actionable(model))),
          effect.none(),
        )
      }

    Ok(keys.Approve) ->
      case model.selected {
        Some(id) -> #(
          model,
          api.acknowledge(id, model.role_id, "acknowledged", GotAction),
        )
        None -> #(model, effect.none())
      }
  }
}

/// Документы, требующие решения (по ним ходим j/k).
fn actionable_ids(model: Model) -> List(String) {
  model.documents
  |> list.filter(fn(d) { api.needs_action(d.status) })
  |> list.map(fn(d) { d.id })
}

fn first_actionable(model: Model) -> String {
  case actionable_ids(model) {
    [first, ..] -> first
    [] -> ""
  }
}

/// Шаг по очереди с закольцовыванием.
fn step_selection(model: Model, delta: Int) -> String {
  let ids = actionable_ids(model)
  let count = list.length(ids)

  case count {
    0 -> ""
    _ -> {
      let current = case model.selected {
        Some(id) -> index_of(ids, id)
        None -> -1
      }

      let next = case delta > 0 {
        True -> modulo(current + 1, count)
        False ->
          case current <= 0 {
            True -> count - 1
            False -> current - 1
          }
      }

      case nth(ids, next) {
        Ok(id) -> id
        Error(_) -> first_actionable(model)
      }
    }
  }
}

/// Элемент по индексу (в stdlib 1.x list.at удалён).
fn nth(items: List(String), index: Int) -> Result(String, Nil) {
  case items {
    [] -> Error(Nil)
    [head, ..tail] ->
      case index <= 0 {
        True -> Ok(head)
        False -> nth(tail, index - 1)
      }
  }
}

fn index_of(items: List(String), needle: String) -> Int {
  case items {
    [] -> -1
    [head, ..tail] ->
      case head == needle {
        True -> 0
        False ->
          case index_of(tail, needle) {
            -1 -> -1
            n -> n + 1
          }
      }
  }
}

fn modulo(value: Int, base: Int) -> Int {
  case base <= 0 {
    True -> 0
    False ->
      case value >= 0 {
        True -> value - { value / base } * base
        False -> value + base
      }
  }
}

/// Заполняет форму одним из трёх сценариев тест-драйва.
fn apply_preset(model: Model, preset: Preset) -> Model {
  case preset {
    ValidContract ->
      Model(
        ..model,
        form_title: "Распоряжение о служебном переводе на декабрь",
        form_amount: "150000",
      )
    SlopTest -> Model(..model, form_title: "Коротко", form_amount: "150000")
    LimitTest ->
      Model(
        ..model,
        form_title: "Приказ сверх лимита роли",
        form_amount: "90000000",
      )
  }
}

/// Число из строки формы; при мусоре — 0 (сервер всё равно проверит правила).
fn parse_amount(raw: String) -> Int {
  case int.parse(string.trim(raw)) {
    Ok(n) -> n
    Error(_) -> 0
  }
}

fn error_text(err: api.ApiError) -> String {
  case err {
    api.NetworkError -> "Автономный режим: показан локальный набор данных"
    api.DecodeError(detail) -> "Не удалось разобрать ответ сервера: " <> detail
    api.Rejected(_, detail) -> "Действие отклонено: " <> detail
  }
}

// ─── View ────────────────────────────────────────────────────────────────────

fn view(model: Model) -> Element(Message) {
  html.div([attribute.class("app")], [
    header(model),
    html.div([attribute.class("shell")], [
      rail(model),
      html.div(
        [
          attribute.class("splitter"),
          attribute.attribute("data-split", "left"),
          attribute.attribute(
            "title",
            "Потяните, чтобы изменить ширину. Двойной клик — сброс.",
          ),
        ],
        [],
      ),
      main_area(model),
      html.div(
        [
          attribute.class("splitter"),
          attribute.attribute("data-split", "right"),
          attribute.attribute(
            "title",
            "Потяните, чтобы изменить ширину. Двойной клик — сброс.",
          ),
        ],
        [],
      ),
      context_panel(model),
    ]),
    bottom_tabs(model),
    help_overlay(model),
  ])
}

/// Нижняя панель навигации — только на мобильном (CSS hidden на десктопе).
/// Не добавляет кнопок в шапку: Calm UI <= 3 сохраняется.
fn bottom_tabs(_model: Model) -> Element(Message) {
  html.nav([attribute.class("bottom-tabs")], [
    html.button([attribute.class("bottom-tab"), event.on_click(GoTo(Tasks))], [
      html.text("Задачи"),
    ]),
    html.button(
      [attribute.class("bottom-tab"), event.on_click(GoTo(Meetings))],
      [html.text("Совещания")],
    ),
    html.button(
      [attribute.class("bottom-tab"), event.on_click(GoTo(Vacations))],
      [html.text("Отпуска")],
    ),
    html.button([attribute.class("bottom-tab"), event.on_click(GoTo(Routes))], [
      html.text(routes.screen_title),
    ]),
    html.button([attribute.class("bottom-tab"), event.on_click(ToggleForm)], [
      html.text("+ Новый"),
    ]),
  ])
}

/// Шпаргалка горячих клавиш в том же оверлее, без кнопок в шапке (Calm UI).
fn help_overlay(model: Model) -> Element(Message) {
  case model.help_open {
    False -> html.div([], [])
    True ->
      html.div([attribute.class("overlay"), event.on_click(ToggleHelp)], [
        html.div([attribute.class("palette help-panel")], [
          html.div([attribute.class("drawer-head")], [
            html.strong([], [html.text("Горячие клавиши")]),
            html.button(
              [attribute.class("link-back"), event.on_click(ToggleHelp)],
              [
                html.text("×"),
              ],
            ),
          ]),
          html.dl(
            [attribute.class("help-list")],
            list.map(keys.help_text(), fn(item) {
              let #(combination, description) = item
              html.div([], [
                html.dt([], [html.code([], [html.text(combination)])]),
                html.dd([], [html.text(description)]),
              ])
            }),
          ),
          html.p([attribute.class("aside-note")], [
            html.text(
              "Клавиши не перехватываются, пока курсор в поле ввода — кроме Esc и Ctrl+K.",
            ),
          ]),
        ]),
      ])
  }
}

fn header(model: Model) -> Element(Message) {
  html.header([attribute.class("header")], [
    html.button(
      [
        attribute.type_("button"),
        attribute.id("fd-rail-toggle"),
        attribute.class("header-btn rail-toggle"),
        attribute.attribute("aria-controls", "fd-ia-nav"),
        attribute.attribute("aria-expanded", case model.rail_open {
          True -> "true"
          False -> "false"
        }),
        attribute.attribute("aria-label", "Открыть разделы навигации"),
        event.on_click(ToggleRail),
      ],
      [html.text("☰ Разделы")],
    ),
    html.div([attribute.class("brand")], [
      html.strong([], [html.text("FrontierDoc")]),
      html.span([], [html.text("СЭД и моделирование процессов")]),
    ]),
    html.div([attribute.class("role-switch")], [
      html.span([attribute.class("muted")], [html.text("Роль:")]),
      html.select(
        [event.on_change(SwitchRole)],
        list.map(effective_roles(model.roles), fn(role) {
          let #(id, title) = role
          html.option(
            [attribute.value(id), attribute.selected(id == model.role_id)],
            role_option_label(title),
          )
        }),
      ),
    ]),
    // Единая спокойная строка статуса (v61.0.0, ТЗ №221: без Storage: ETS).
    case model.offline {
      True ->
        html.span([attribute.class("offline-badge")], [
          html.text("○ Автономно (демо на устройстве)"),
        ])
      False ->
        html.span([attribute.class("sse-indicator")], [
          html.text(sse.status_label(model.sse_status)),
        ])
    },
    html.button([attribute.class("header-btn"), event.on_click(Reload)], [
      html.text(case model.loading {
        True -> "Обновление…"
        False -> "Обновить"
      }),
    ]),
  ])
}

fn short_title(title: String) -> String {
  let base = case list.first(string.split(title, "—")) {
    Ok(part) -> part
    Error(_) -> title
  }

  string.slice(string.trim(base), 0, 34)
}

/// Понятная пользователю формулировка вместо технического шифра правила.
fn rule_label(code: String) -> String {
  case code {
    "AI-ANTISLOP-SIGNAL" ->
      "В тексте остался незаполненный шаблон или слишком короткий заголовок (AI-ANTISLOP-SIGNAL)"
    "OPENAPI-TYPESPEC-STRICT" ->
      "Сумма документа превышает допустимый предел полномочий вашей должности (OPENAPI-TYPESPEC-STRICT)"
    "ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY" ->
      "Даты отпуска пересекаются с другим отпуском или не назначен доступный замещающий (ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY)"
    "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM" ->
      "Не собран кворум подтверждённых участников совещания (EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM)"
    _ -> code
  }
}

/// Два мандата с одинаковой должностью различаются подразделением,
/// поэтому в селекторе карточки добавляем короткий суффикс.
fn role_option_label(title: String) -> String {
  case string.split(title, "—") {
    [base, suffix, ..] ->
      string.trim(base)
      <> " ("
      <> string.slice(string.trim(suffix), 0, 18)
      <> ")"
    _ -> short_title(title)
  }
}

/// Серверные роли предпочитаются, но неполный или пустой список заменяется
/// встроенными должностями — селектор никогда не бывает пустым.
fn effective_roles(roles: List(#(String, String))) -> List(#(String, String)) {
  case list.length(roles) >= list.length(default_roles) {
    True -> roles
    False -> default_roles
  }
}

fn rail_screen(item: RailItem) -> Screen {
  case item {
    RailDocuments -> Tasks
    RailRoutes -> Routes
    RailMeetings -> Meetings
    RailPending -> Tasks
    RailVacations -> Vacations
    RailQuarantine -> Tasks
    RailSyncToken -> Sync
    RailCapsules -> Sync
    RailRegistry -> Tasks
  }
}

fn default_rail_item(screen: Screen) -> RailItem {
  case screen {
    Tasks -> RailDocuments
    Routes -> RailRoutes
    Meetings -> RailMeetings
    Vacations -> RailVacations
    Sync -> RailSyncToken
  }
}

/// Левое дерево навигации (v64.2.0): DESIGN.md §2 и эталон
/// `UI_Skills_and_Design_Contract/frontierdoc_minimalist_nav_v64_2.html`.
///
/// Спокойный аккордеон: четыре ветки, вложенные пункты за линией 1px #EAEAEA,
/// без рамок и «кнопочного шума», активный пункт — только цвет и полужирный.
/// Ветки переключаются кнопкой с aria-expanded (идемпотентно), есть поиск.
fn rail(model: Model) -> Element(Message) {
  let actionable =
    list.filter(model.documents, fn(d) { api.needs_action(d.status) })

  let approvals =
    list.filter(model.documents, fn(d) { d.status == "broadcasted" })

  let quarantine =
    list.filter(model.documents, fn(d) { d.status == "quarantined" })

  let filter = string.lowercase(model.rail_filter)

  let matches = fn(label: String) {
    case filter == "" {
      True -> True
      False -> string.contains(string.lowercase(label), filter)
    }
  }

  let groups = [
    #("docs", "Документы", [
      RailLeaf(
        RailDocuments,
        "Входящие",
        int.to_string(list.length(actionable)),
      ),
      RailLeaf(
        RailPending,
        "Согласование",
        int.to_string(list.length(approvals)),
      ),
      RailLeaf(
        RailRegistry,
        "Реестр документов",
        int.to_string(list.length(model.documents)),
      ),
      RailLeaf(
        RailQuarantine,
        "Карантин",
        int.to_string(list.length(quarantine)),
      ),
      RailLeaf(RailVacations, "Отпуска", ""),
      RailAction("mps_player", "Читалка указов МПС", ""),
    ]),
    #("processes", "Процессы и прогнозы", [
      RailAction("process_map", "Карта процессов", ""),
      RailAction("imperial_map", "Карта империи (1708–1917)", ""),
      RailAction("reference_graph", "Граф ссылок", ""),
      RailLeaf(RailRoutes, "Монте-Карло", ""),
      RailAction("forecast", "Нагрузка", ""),
    ]),
    #("assistants", "Цифровые помощники", [
      RailAction("agents_hub", "Журнал агентов", ""),
      RailAction("initiative", "Инициативы", ""),
      RailAction("meeting_cycle", "Подготовка к совещанию", ""),
      RailLeaf(RailMeetings, "Совещания", ""),
      RailAction("day_without_routine", "Решено помощником", ""),
    ]),
    #("control", "Контроль и аудит", [
      RailAction("merkle_journal", "Журнал Меркла", ""),
      RailAction("rule_inspector", "Полномочия (МЧД-003)", ""),
      RailAction("selftest", "Проверка целостности", ""),
      RailLeaf(RailSyncToken, "Синхронизация и токен", ""),
      RailLeaf(RailCapsules, "Экспорт и импорт капсул", ""),
    ]),
  ]

  let shown =
    list.filter(groups, fn(group) {
      let #(_key, _label, entries) = group
      list.any(entries, fn(entry) { matches(rail_entry_label(entry)) })
    })

  let searching = filter != ""

  let rail_class = case model.rail_open {
    True -> "rail drawer-open"
    False -> "rail"
  }

  html.nav(
    [
      attribute.class(rail_class),
      attribute.id("fd-ia-nav"),
      attribute.attribute("aria-label", "Навигация СЭД"),
    ],
    [
      html.div([attribute.class("ia-search-wrap")], [
        html.input([
          attribute.type_("search"),
          attribute.class("ia-search"),
          attribute.placeholder("Поиск по разделам..."),
          attribute.attribute("aria-label", "Поиск по разделам"),
          attribute.value(model.rail_filter),
          event.on_input(SetRailFilter),
        ]),
      ]),
      html.div(
        [attribute.class("ia-groups")],
        list.map(shown, fn(group) {
          let #(key, label, entries) = group
          ia_branch(
            key,
            label,
            searching || list.contains(model.rail_groups, key),
            rail_group_has_active(entries, model.rail_item),
            list.map(
              list.filter(entries, fn(entry) {
                matches(rail_entry_label(entry))
              }),
              fn(entry) { rail_entry_element(entry, model.rail_item) },
            ),
          )
        }),
      ),
      case shown {
        [] ->
          html.div([attribute.class("ia-empty")], [
            html.text("Разделы не найдены"),
          ])
        _ -> html.div([], [])
      },
    ],
  )
}

/// Пункт дерева: экран приложения либо JS-панель без собственного экрана.
type RailEntry {
  RailLeaf(RailItem, String, String)
  RailAction(String, String, String)
}

fn rail_entry_label(entry: RailEntry) -> String {
  case entry {
    RailLeaf(_target, label, _count) -> label
    RailAction(_action, label, _count) -> label
  }
}

fn rail_group_has_active(entries: List(RailEntry), current: RailItem) -> Bool {
  list.any(entries, fn(entry) {
    case entry {
      RailLeaf(target, _label, _count) -> target == current
      RailAction(_action, _label, _count) -> False
    }
  })
}

fn rail_entry_element(entry: RailEntry, current: RailItem) -> Element(Message) {
  case entry {
    RailLeaf(target, label, count) -> rail_leaf(label, target, current, count)
    RailAction(action, label, count) -> tree_action_item(label, action, count)
  }
}

fn rail_leaf(
  label: String,
  target: RailItem,
  current: RailItem,
  count: String,
) -> Element(Message) {
  html.button(
    [
      case target == current {
        True -> attribute.class("rail-item active")
        False -> attribute.class("rail-item")
      },
      attribute.attribute("aria-current", case target == current {
        True -> "page"
        False -> "false"
      }),
      event.on_click(GoToRail(target)),
    ],
    [
      html.span([], [html.text(label)]),
      case count {
        "" -> html.span([], [])
        n -> html.span([attribute.class("badge")], [html.text(n)])
      },
    ],
  )
}

/// Ветка дерева: заголовок-кнопка с aria-expanded и SVG-шевроном.
fn ia_branch(
  key: String,
  label: String,
  opened: Bool,
  has_active: Bool,
  items: List(Element(Message)),
) -> Element(Message) {
  html.div(
    [
      case has_active {
        True -> attribute.class("ia-branch has-active")
        False -> attribute.class("ia-branch")
      },
    ],
    [
      html.button(
        [
          attribute.type_("button"),
          attribute.class("ia-branch-hdr"),
          attribute.attribute("aria-expanded", case opened {
            True -> "true"
            False -> "false"
          }),
          attribute.attribute("aria-controls", "fd-ia-group-" <> key),
          event.on_click(ToggleRailGroup(key)),
        ],
        [rail_chevron(), html.span([], [html.text(label)])],
      ),
      html.div(
        [
          attribute.class("ia-children"),
          attribute.id("fd-ia-group-" <> key),
          case opened {
            True -> attribute.attribute("data-open", "true")
            False -> attribute.attribute("hidden", "")
          },
        ],
        items,
      ),
    ],
  )
}

/// Шеврон эталона: тонкая SVG-стрелка, поворот на 90° у раскрытой ветки.
fn rail_chevron() -> Element(Message) {
  svg.svg(
    [
      attribute.class("chevron"),
      attribute.attribute("viewBox", "0 0 16 16"),
      attribute.attribute("fill", "none"),
      attribute.attribute("stroke", "currentColor"),
      attribute.attribute("stroke-width", "1.75"),
      attribute.attribute("stroke-linecap", "round"),
      attribute.attribute("stroke-linejoin", "round"),
      attribute.attribute("aria-hidden", "true"),
    ],
    [svg.path([attribute.attribute("d", "M6 3.5L10.5 8L6 12.5")])],
  )
}

fn toggle_group(groups: List(String), key: String) -> List(String) {
  case list.contains(groups, key) {
    True -> list.filter(groups, fn(group) { group != key })
    False -> list.append(groups, [key])
  }
}

fn tree_action_item(
  label: String,
  action: String,
  count: String,
) -> Element(Message) {
  html.button(
    [
      attribute.type_("button"),
      attribute.class("rail-item"),
      attribute.attribute("data-ia-action", action),
      // Выбор пункта закрывает мобильную панель дерева (UI-02.3).
      event.on_click(CloseRail),
    ],
    [
      html.span([], [html.text(label)]),
      case count {
        "" -> html.span([], [])
        n -> html.span([attribute.class("badge")], [html.text(n)])
      },
    ],
  )
}

fn offline_demo_documents() -> List(api.Document) {
  [
    api.Document(
      id: "DEMO-2026-01",
      title: "Поручение по итогам оперативного совещания (демо)",
      status: "broadcasted",
      amount: 120_000,
      quorum_met: False,
      addressees: 3,
      signer: "Руководитель",
      home_unit: "Центральный офис",
    ),
    api.Document(
      id: "DEMO-2026-02",
      title: "Согласование маршрута обработки обращений (демо)",
      status: "broadcasted",
      amount: 85_000,
      quorum_met: False,
      addressees: 2,
      signer: "Руководитель подразделения",
      home_unit: "Отдел процессов",
    ),
    api.Document(
      id: "DEMO-2026-03",
      title: "Техническая сводка помощника по срокам исполнения (демо)",
      status: "quorum_reached",
      amount: 0,
      quorum_met: True,
      addressees: 1,
      signer: "Руководитель",
      home_unit: "Аналитика",
    ),
  ]
}

fn role_display_name(
  role_id: String,
  roles: List(#(String, String)),
) -> String {
  case list.find(effective_roles(roles), fn(r) { r.0 == role_id }) {
    Ok(#(_, title)) -> short_title(title)
    Error(_) ->
      case role_id {
        "caesar" -> "Руководитель"
        "gallia" -> "Руководитель подразделения"
        "hispania" -> "Координатор"
        "britannia" -> "Специалист"
        "admin" -> "Администратор системы"
        _ -> "Специалист"
      }
  }
}

/// Центральная область: очередь задач или экран решения.
fn main_area(model: Model) -> Element(Message) {
  case model.screen {
    Meetings -> meetings_screen(model)
    Vacations -> vacations_screen(model)
    Routes -> routes_screen(model)
    Sync -> sync_screen(model)
    Tasks ->
      case model.selected {
        Some(id) ->
          case list.find(model.documents, fn(d) { d.id == id }) {
            Ok(doc) -> decision_screen(model, doc)
            Error(_) -> queue_screen(model)
          }

        None -> queue_screen(model)
      }
  }
}

fn meetings_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Совещания")]),
    html.p([attribute.class("muted")], [
      html.text("Кворум и идемпотентность подтверждений — Фронтир #18."),
    ]),
    meeting_form(model),
    case model.meeting {
      None -> html.div([attribute.class("empty")], [html.text("Загрузка…")])
      Some(meeting) ->
        html.div([], [
          html.div([attribute.class("doc-card")], [
            doc_field("Совещание", meeting.id),
            doc_field("Статус", case meeting.status {
              "ok" -> "кворум собран"
              _ -> "требует внимания"
            }),
            doc_field(
              "Участников",
              int.to_string(list.length(meeting.participants)),
            ),
          ]),
          case meeting.violations {
            [] ->
              html.div([attribute.class("alert alert-ok")], [
                html.text("Нарушений нет"),
              ])
            vs ->
              html.div([attribute.class("alert alert-error")], [
                html.text(
                  "Нарушения: " <> string.join(list.map(vs, rule_label), ", "),
                ),
              ])
          },
          html.a(
            [
              attribute.class("action action-secondary"),
              attribute.href(
                "/api/meetings/" <> meeting.id <> "/participants.docx",
              ),
              attribute.attribute("download", ""),
            ],
            [html.text("Скачать список участников (.docx)")],
          ),
          html.h2([attribute.class("h2")], [html.text("Участники")]),
          html.ul(
            [attribute.class("task-list")],
            list.map(meeting.participants, fn(p) {
              html.li([attribute.class("task")], [
                html.div([attribute.class("task-main")], [
                  html.div([attribute.class("task-title")], [html.text(p.name)]),
                  html.div([attribute.class("task-meta")], [
                    html.text(p.role),
                    html.text(" · "),
                    html.text(case p.status {
                      "confirmed" -> "подтвердил"
                      "pending" -> "ожидает"
                      "declined" -> "отклонил"
                      other -> other
                    }),
                  ]),
                ]),
              ])
            }),
          ),
        ])
    },
  ])
}

fn meeting_form(model: Model) -> Element(Message) {
  html.div([attribute.class("drawer inline meeting-form")], [
    html.div([attribute.class("drawer-head")], [
      html.strong([], [html.text("Проверить совещание")]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Номер совещания")]),
      html.input([
        attribute.type_("text"),
        attribute.value(model.meeting_id),
        event.on_input(SetMeetingId),
      ]),
    ]),
    html.div([attribute.class("presets meeting-m6")], [
      html.label([attribute.class("field")], [
        html.span([], [html.text("Длительность, мин")]),
        html.input([
          attribute.type_("number"),
          attribute.value(model.meeting_minutes),
          event.on_input(SetMeetingMinutes),
        ]),
      ]),
      html.label([attribute.class("field")], [
        html.span([], [html.text("Грейды")]),
        html.input([
          attribute.type_("text"),
          attribute.value(model.meeting_grades),
          event.on_input(SetMeetingGrades),
        ]),
      ]),
    ]),
    html.div([attribute.class("presets")], [
      html.label([attribute.class("field")], [
        html.span([], [html.text("Подтвердили")]),
        html.input([
          attribute.type_("number"),
          attribute.value(model.meeting_confirmed),
          event.on_input(SetMeetingConfirmed),
        ]),
      ]),
      html.label([attribute.class("field")], [
        html.span([], [html.text("Требуется")]),
        html.input([
          attribute.type_("number"),
          attribute.value(model.meeting_required),
          event.on_input(SetMeetingRequired),
        ]),
      ]),
    ]),
    html.div([attribute.class("meeting-actions")], [
      html.button(
        [
          attribute.class("action action-primary"),
          event.on_click(PreflightMeeting),
        ],
        [html.text("Проверить до совещания")],
      ),
      html.button(
        [
          attribute.class("action action-secondary"),
          event.on_click(SubmitMeeting),
        ],
        [html.text("Проверить кворум")],
      ),
    ]),
    case model.meeting_preflight {
      None -> html.div([], [])
      Some(preflight) ->
        html.div([attribute.class("meeting-preflight")], [
          html.div([attribute.class("stat-value")], [
            html.text(
              "Стоимость "
              <> int.to_string(preflight.cost_rub)
              <> " ₽ · "
              <> int.to_string(preflight.burn_rate_per_min_rub)
              <> " ₽/мин",
            ),
          ]),
          html.div(
            [
              attribute.class(case preflight.call_needed {
                False -> "alert alert-ok"
                True -> "alert alert-warn"
              }),
            ],
            [
              html.text(case preflight.call_needed {
                False ->
                  "Совещание не нужно: условия уже сходятся автоматически."
                True ->
                  "Нужен созвон: "
                  <> case preflight.reason_codes {
                    [] -> "уточните параметры."
                    codes -> string.join(codes, ", ")
                  }
              }),
            ],
          ),
        ])
    },
    case model.meeting_result {
      None -> html.div([], [])
      Some(decision) ->
        case decision.result {
          "ok" ->
            html.div([attribute.class("alert alert-ok")], [
              html.text("Кворум собран, подтверждения идемпотентны."),
            ])
          other ->
            html.div([attribute.class("alert alert-error")], [
              html.text("Нарушения (" <> other <> "): "),
              html.text(string.join(
                list.map(decision.violations, rule_label),
                ", ",
              )),
            ])
        }
    },
  ])
}

fn vacation_form(model: Model) -> Element(Message) {
  html.div([attribute.class("drawer inline")], [
    html.div([attribute.class("drawer-head")], [
      html.strong([], [html.text("Заявка на отпуск")]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Начало (1..31)")]),
      html.input([
        attribute.type_("number"),
        attribute.value(model.vac_start),
        event.on_input(SetVacStart),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Окончание")]),
      html.input([
        attribute.type_("number"),
        attribute.value(model.vac_end),
        event.on_input(SetVacEnd),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Замещающий (И.О.)")]),
      html.input([
        attribute.type_("text"),
        attribute.value(model.vac_deputy),
        event.on_input(SetVacDeputy),
      ]),
    ]),
    html.button(
      [attribute.class("action action-primary"), event.on_click(SubmitVacation)],
      [html.text("Подать заявку")],
    ),
    case model.vac_result {
      None -> html.div([], [])
      Some(decision) ->
        case decision.allowed {
          True ->
            html.div([attribute.class("alert alert-ok")], [
              html.text("Заявка принята: пересечений нет, замещающий готов."),
            ])
          False ->
            html.div([attribute.class("alert alert-error")], [
              html.div([], [html.text("Не принято:")]),
              html.ul(
                [],
                list.map(decision.reason_codes, fn(code) {
                  html.li([], [html.text(rule_label(code))])
                }),
              ),
            ])
        }
    },
  ])
}

fn vacations_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Отпуска и замещения")]),
    html.p([attribute.class("muted")], [
      html.text(
        "Пересечения интервалов и готовность замещающего — Фронтир #25.",
      ),
    ]),
    vacation_form(model),
    case model.vacations {
      None -> html.div([attribute.class("empty")], [html.text("Загрузка…")])
      Some(v) ->
        html.div([], [
          case v.violations {
            [] ->
              html.div([attribute.class("alert alert-ok")], [
                html.text("Пересечений нет"),
              ])
            vs ->
              html.div([attribute.class("alert alert-error")], [
                html.text(
                  "Нарушения: " <> string.join(list.map(vs, rule_label), ", "),
                ),
              ])
          },
          html.ul(
            [attribute.class("task-list")],
            list.map(v.requests, fn(r) {
              html.li([attribute.class("task")], [
                html.div([attribute.class("task-main")], [
                  html.div([attribute.class("task-title")], [
                    html.text(r.employee),
                  ]),
                  html.div([attribute.class("task-meta")], [
                    html.text(r.period),
                    html.text(" · "),
                    html.text(int.to_string(r.days)),
                    html.text(" дн. · замещающий: "),
                    html.text(r.deputy),
                    html.text(" · "),
                    html.text(r.status),
                  ]),
                ]),
              ])
            }),
          ),
        ])
    },
  ])
}

/// Экран «Маршруты»: описание графа, локальная проверка и прогноз.
/// Все действия находятся внутри вкладки — шапка не меняется (Calm UI).
/// Экран «Маршруты»: визуальный конструктор + локальная проверка движком.
/// Все действия внутри вкладки; шапка не меняется (Calm UI).
fn routes_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main routes-screen")], [
    html.h1([attribute.class("h1")], [html.text(routes.screen_title)]),
    html.p([attribute.class("muted")], [html.text(routes.screen_hint)]),
    html.div(
      [
        attribute.class("route-studio-host"),
        attribute.attribute("id", "route-studio"),
      ],
      [],
    ),
    html.details(
      [
        attribute.class("route-technical"),
        attribute.attribute("open", ""),
      ],
      [
        html.summary([], [html.text("Технический контур маршрута (BPMN)")]),
        html.label([attribute.class("field")], [
          html.textarea(
            [
              attribute.class("route-model route-model-compact"),
              attribute.attribute("rows", "4"),
              event.on_input(SetRouteModel),
            ],
            model.route_model,
          ),
        ]),
        html.div([attribute.class("presets route-actions")], [
          html.button(
            [
              attribute.class("action action-secondary"),
              event.on_click(RouteImport),
            ],
            [html.text(routes.import_action)],
          ),
          html.button(
            [
              attribute.class("action action-secondary"),
              event.on_click(RouteExport),
            ],
            [html.text(routes.export_action)],
          ),
        ]),
        html.div([attribute.class("presets route-params")], [
          html.label([attribute.class("field")], [
            html.span([], [html.text(routes.seed_label)]),
            html.input([
              attribute.type_("text"),
              attribute.value(model.route_seed),
              attribute.attribute("inputmode", "numeric"),
              attribute.attribute("pattern", "[0-9]*"),
              event.on_input(SetRouteSeed),
            ]),
          ]),
          html.label([attribute.class("field")], [
            html.span([], [html.text(routes.runs_label)]),
            html.input([
              attribute.type_("number"),
              attribute.value(model.route_runs),
              event.on_input(SetRouteRuns),
            ]),
          ]),
        ]),
        html.button(
          [
            attribute.class("action action-primary"),
            event.on_click(RouteSimulate),
          ],
          [html.text(routes.primary_action)],
        ),
      ],
    ),
    case model.route_note {
      None -> html.div([], [])
      Some(note) ->
        html.div([attribute.class("import-note")], [html.text(note)])
    },
    case model.route_validation {
      None -> html.div([], [])
      Some(report) -> route_validation_view(report)
    },
    case model.route_simulation {
      None -> html.div([], [])
      Some(simulation) -> route_simulation_view(simulation)
    },
  ])
}

fn route_validation_view(report: routes.RouteValidation) -> Element(Message) {
  let alert_kind = case report.issues {
    [] -> "alert alert-ok"
    _ -> "alert alert-error"
  }

  html.section([attribute.class("route-report")], [
    html.h2([attribute.class("h2")], [html.text(routes.validation_heading)]),
    html.div([attribute.class(alert_kind)], [
      html.text(report.message),
      case report.issues {
        [] -> html.div([], [])
        issues ->
          html.ul(
            [],
            list.map(issues, fn(issue) { html.li([], [html.text(issue)]) }),
          )
      },
    ]),
  ])
}

fn route_simulation_view(simulation: routes.Simulation) -> Element(Message) {
  html.section([attribute.class("route-report")], [
    html.h2([attribute.class("h2")], [html.text(routes.simulation_heading)]),
    html.div([attribute.class("route-grid")], [
      route_stat(
        routes.label_min,
        routes.format_duration(simulation.min_duration_ms),
      ),
      route_stat(
        routes.label_mean,
        routes.format_duration(simulation.mean_duration_ms),
      ),
      route_stat(
        routes.label_p50,
        routes.format_duration(simulation.p50_duration_ms),
      ),
      route_stat(
        routes.label_p90,
        routes.format_duration(simulation.p90_duration_ms),
      ),
      route_stat(
        routes.label_p95,
        routes.format_duration(simulation.p95_duration_ms),
      ),
      route_stat(
        routes.label_on_time,
        routes.on_time_text(simulation.on_time_rate),
      ),
      route_stat(
        routes.label_mean_cost,
        routes.format_rubles(simulation.mean_cost),
      ),
    ]),
    case routes.bottleneck(simulation) {
      None ->
        html.div([attribute.class("alert alert-warn")], [
          html.text(routes.bottleneck_none),
        ])
      Some(load) ->
        html.div([attribute.class("alert alert-warn bottleneck")], [
          html.strong([], [
            html.text(routes.bottleneck_prefix <> ": " <> load.role),
          ]),
          html.div([attribute.class("small")], [
            html.text(
              routes.load_label
              <> " "
              <> routes.format_percent(load.utilization)
              <> ". "
              <> routes.wait_label
              <> " "
              <> routes.format_duration(load.mean_waiting_ms)
              <> ".",
            ),
          ]),
        ])
    },
    html.p([attribute.class("hint")], [
      html.text(
        routes.completed_runs_label
        <> ": "
        <> int.to_string(simulation.completed_runs)
        <> ".",
      ),
    ]),
  ])
}

fn route_stat(label: String, value: String) -> Element(Message) {
  html.div([attribute.class("stat")], [
    html.span([attribute.class("stat-label")], [html.text(label)]),
    html.strong([attribute.class("stat-value")], [html.text(value)]),
  ])
}

fn queue_screen(model: Model) -> Element(Message) {
  let sorted = fn(docs: List(api.Document)) {
    list.sort(docs, fn(a, b) {
      case string.compare(a.id, b.id) {
        order.Gt -> order.Lt
        other -> other
      }
    })
  }

  let actionable =
    sorted(list.filter(model.documents, fn(d) { api.needs_action(d.status) }))

  let approvals =
    sorted(list.filter(model.documents, fn(d) { d.status == "broadcasted" }))

  let quarantined =
    sorted(list.filter(model.documents, fn(d) { d.status == "quarantined" }))

  let #(title, note, empty_text, view_docs) = case model.rail_item {
    RailRegistry -> #(
      "Реестр документов",
      "Документов в реестре: "
        <> int.to_string(list.length(model.documents))
        <> ".",
      "Реестр пуст — документов ещё нет.",
      sorted(model.documents),
    )
    RailQuarantine -> #(
      "Карантин",
      "Документов в карантине: "
        <> int.to_string(list.length(quarantined))
        <> ".",
      "Карантин пуст.",
      quarantined,
    )
    RailPending -> #(
      "Согласование",
      "Ожидают согласования: " <> int.to_string(list.length(approvals)) <> ".",
      "Нет документов на согласовании.",
      approvals,
    )
    _ -> #(
      "Мои задачи",
      int.to_string(list.length(actionable))
        <> " "
        <> plural(
        list.length(actionable),
        "решение ждёт",
        "решения ждут",
        "решений ждут",
      )
        <> " вас.",
      "Очередь пуста — все решения приняты.",
      actionable,
    )
  }

  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text(title)]),
    html.p([attribute.class("muted")], [html.text(note)]),
    case model.error {
      Some(err) ->
        html.div(
          [
            attribute.class(case model.offline {
              True -> "alert alert-ok"
              False -> "alert alert-error"
            }),
          ],
          [html.text(err)],
        )
      None -> html.div([], [])
    },
    case model.action_result {
      Some(text) ->
        html.div([attribute.class("alert alert-ok")], [
          html.text("Готово: " <> text),
        ])
      None -> html.div([], [])
    },
    case view_docs {
      [] -> html.div([attribute.class("empty")], [html.text(empty_text)])

      docs ->
        html.ul([attribute.class("task-list")], list.map(docs, task_row(model)))
    },
  ])
}

fn plural(n: Int, one: String, few: String, many: String) -> String {
  let mod10 = n % 10
  let mod100 = n % 100

  case mod10 == 1 && mod100 != 11 {
    True -> one
    False ->
      case mod10 >= 2 && mod10 <= 4 && { mod100 < 12 || mod100 > 14 } {
        True -> few
        False -> many
      }
  }
}

fn task_row(model: Model) -> fn(api.Document) -> Element(Message) {
  fn(doc: api.Document) {
    html.li(
      [
        attribute.class("task"),
        event.on_click(SelectDocument(doc.id)),
      ],
      [
        html.div([attribute.class("task-main")], [
          html.div([attribute.class("task-title")], [html.text(doc.title)]),
          html.div([attribute.class("task-meta")], [
            html.text(doc.id),
            html.text(" · "),
            html.text(api.status_label(doc.status)),
            html.text(" · "),
            html.text(currency(doc.amount)),
            html.text(" · адресатов: "),
            html.text(int.to_string(doc.addressees)),
          ]),
        ]),
        case model.last_action {
          Some(id) if id == doc.id ->
            html.span([attribute.class("task-flag")], [
              html.text("выполняется…"),
            ])
          _ ->
            html.span([attribute.class("task-cta")], [html.text("Открыть →")])
        },
      ],
    )
  }
}

fn currency(amount: Int) -> String {
  let s = int.to_string(amount)

  let grouped = case string.length(s) > 3 {
    True -> grouped_thousands(s)
    False -> s
  }

  grouped <> " ₽"
}

fn grouped_thousands(s: String) -> String {
  let len = string.length(s)
  let first = len % 3
  let head = string.slice(s, 0, first)
  let tail = string.slice(s, first, len)

  let chunks =
    tail
    |> chunk3
    |> list.intersperse(" ")
    |> string.concat

  case first {
    0 -> chunks
    _ -> head <> " " <> chunks
  }
}

fn chunk3(s: String) -> List(String) {
  case string.length(s) >= 3 {
    True -> [string.slice(s, 0, 3), ..chunk3(string.drop_start(s, 3))]
    False ->
      case string.length(s) > 0 {
        True -> [s]
        False -> []
      }
  }
}

/// Экран решения: документ, контекст и три первичных действия.
fn decision_screen(model: Model, doc: api.Document) -> Element(Message) {
  html.main([attribute.class("main main-decision")], [
    html.button([attribute.class("link-back"), event.on_click(CloseDecision)], [
      html.text("← К очереди"),
    ]),
    html.h1([attribute.class("h1")], [html.text(doc.title)]),
    html.div([attribute.class("doc-card")], [
      doc_field("Регистрационный номер", doc.id),
      doc_field("Статус", api.status_label(doc.status)),
      doc_field("Сумма", currency(doc.amount)),
      doc_field("Подписант", doc.signer),
      doc_field("Подразделение", doc.home_unit),
      doc_field("Адресатов", int.to_string(doc.addressees)),
      doc_field("Кворум", case doc.quorum_met {
        True -> "достигнут"
        False -> "не достигнут"
      }),
    ]),
    html.div([attribute.class("actions")], [
      action_button("Согласовать", "acknowledged", doc.id, "primary"),
      action_button("На доработку", "disputed", doc.id, "secondary"),
      action_button("Отозвать", "revoked", doc.id, "danger"),
    ]),
    // Селектор роли внутри карточки: действия зависят от мандата (NIST RBAC).
    html.div([attribute.class("role-line")], [
      html.label([attribute.class("muted small")], [
        html.text("Действовать как: "),
        html.select(
          [
            attribute.class("doc-role-select"),
            event.on_change(SwitchRole),
          ],
          list.map(effective_roles(model.roles), fn(role) {
            let #(id, title) = role
            html.option(
              [attribute.value(id), attribute.selected(id == model.role_id)],
              role_option_label(title),
            )
          }),
        ),
      ]),
    ]),
    // История действий: плоский список из /api/state, без ПДн (ATK-08).
    html.div([attribute.class("audit-timeline")], [
      html.div([attribute.class("aside-title")], [
        html.text("История действий"),
      ]),
      case model.audit_events {
        [] ->
          html.div([attribute.class("muted small")], [
            html.text("Событий пока нет"),
          ])
        events ->
          html.ul(
            [attribute.class("audit-list")],
            list.map(events, audit_event_row),
          )
      },
    ]),
    // ─── Вложения документа (Задача 52.1.3) ───
    html.div([attribute.class("attachments")], [
      html.div([attribute.class("aside-title")], [html.text("Вложения")]),
      html.div([attribute.class("attach-actions")], [
        html.button(
          [
            attribute.class("action action-primary"),
            event.on_click(AttachFile(doc.id)),
          ],
          [html.text("+ Прикрепить файл")],
        ),
        html.button(
          [
            attribute.class("action action-secondary"),
            event.on_click(LoadAttachments(doc.id)),
          ],
          [html.text("Обновить список")],
        ),
      ]),
      case model.attachments {
        [] ->
          html.div([attribute.class("muted small")], [html.text("Файлов нет")])
        items ->
          html.ul(
            [attribute.class("attach-list")],
            list.map(items, fn(att) {
              html.li([], [
                html.span([attribute.class("attach-name")], [
                  html.text(att.filename),
                ]),
                html.span([attribute.class("attach-meta")], [
                  html.text(
                    int.to_string(att.size)
                    <> " б · "
                    <> api.short_sha(att.sha256),
                  ),
                ]),
                html.a(
                  [
                    attribute.class("link-back"),
                    attribute.href(
                      "/api/documents/"
                      <> doc.id
                      <> "/attachments/"
                      <> att.att_id,
                    ),
                  ],
                  [html.text("Скачать")],
                ),
              ])
            }),
          )
      },
    ]),
  ])
}

fn audit_event_row(ev: api.AuditEvent) -> Element(Message) {
  html.li([attribute.class("audit-entry")], [
    html.span([attribute.class("audit-seq")], [
      html.text("#" <> int.to_string(ev.seq)),
    ]),
    html.span([attribute.class("audit-event")], [html.text(ev.event)]),
    html.span([attribute.class("audit-meta")], [
      html.text(ev.doc_id <> " · " <> ev.actor <> " · " <> ev.hash_short),
    ]),
  ])
}

fn doc_field(label: String, value: String) -> Element(Message) {
  html.div([attribute.class("doc-field")], [
    html.dt([], [html.text(label)]),
    html.dd([], [html.text(value)]),
  ])
}

fn action_button(
  label: String,
  decision: String,
  doc_id: String,
  kind: String,
) -> Element(Message) {
  html.button(
    [
      attribute.class("action action-" <> kind),
      event.on_click(Decide(doc_id, decision)),
    ],
    [html.text(label)],
  )
}

/// Правая панель контекста.
/// Дровер «+ Новый документ»: живёт в правой панели, не засоряя шапку.
fn new_document_drawer(model: Model) -> Element(Message) {
  html.div([attribute.class("drawer")], [
    html.div([attribute.class("drawer-head")], [
      html.strong([], [html.text("Новый документ")]),
      html.button([attribute.class("link-back"), event.on_click(ToggleForm)], [
        html.text("×"),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Заголовок")]),
      html.input([
        attribute.type_("text"),
        attribute.value(model.form_title),
        attribute.placeholder("Распоряжение о служебном переводе"),
        event.on_input(SetTitle),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Сумма, ₽")]),
      html.input([
        attribute.type_("number"),
        attribute.value(model.form_amount),
        event.on_input(SetAmount),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Текст документа")]),
      html.textarea(
        [
          attribute.placeholder("Содержательный текст приказа без заглушек"),
          event.on_input(SetBody),
        ],
        model.form_body,
      ),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Подразделение")]),
      html.select([event.on_change(SetUnit)], [
        html.option(
          [attribute.value("caesar")],
          "Правительствующий Сенат (Санкт-Петербург)",
        ),
        html.option(
          [attribute.value("agrippa")],
          "Генеральная дирекция (Санкт-Петербург)",
        ),
        html.option([attribute.value("gallia")], "Губернская дирекция"),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Отправитель")]),
      html.select([event.on_change(SetActor)], [
        html.option([attribute.value("human")], "Человек (мандат)"),
        html.option([attribute.value("ai_agent")], "Цифровой сотрудник (ИИ)"),
      ]),
    ]),
    html.div([attribute.class("presets")], [
      html.button(
        [attribute.class("preset"), event.on_click(ApplyPreset(ValidContract))],
        [html.text("Валидный договор")],
      ),
      html.button(
        [attribute.class("preset"), event.on_click(ApplyPreset(SlopTest))],
        [html.text("Тест: короткий заголовок")],
      ),
      html.button(
        [attribute.class("preset"), event.on_click(ApplyPreset(LimitTest))],
        [html.text("Тест: лимит 90 млн")],
      ),
    ]),
    html.button(
      [attribute.class("action action-primary"), event.on_click(SubmitDocument)],
      [html.text("Проверить и отправить")],
    ),
    case model.form_result {
      None -> html.div([], [])
      Some(result) ->
        case result.allowed {
          True ->
            html.div([attribute.class("alert alert-ok")], [
              html.text(
                "Серверная проверка пропущена, документ сохранён в очередь: "
                <> result.doc_id,
              ),
            ])
          False ->
            html.div([attribute.class("alert alert-error")], [
              html.div([], [html.text("Не пройдена проверка:")]),
              html.ul(
                [],
                list.map(result.reason_codes, fn(code) {
                  html.li([], [html.text(rule_label(code))])
                }),
              ),
              html.div([attribute.class("hint")], [html.text(result.hint)]),
            ])
        }
    },
  ])
}

/// Экран настройки синхронизации. Пустой адрес = zero-server (значение по умолчанию).
fn sync_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Синхронизация")]),
    html.p([attribute.class("muted")], [
      html.text(
        "По умолчанию документы остаются на устройстве. Укажите адрес сервера, чтобы отправлять очередь операций.",
      ),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Адрес сервера")]),
      html.input([
        attribute.type_("url"),
        attribute.value(model.sync_url),
        attribute.placeholder("http://localhost:4000/app"),
        event.on_input(SetSyncUrl),
      ]),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Токен доступа")]),
      html.input([
        attribute.type_("password"),
        attribute.value(model.sync_token),
        attribute.placeholder("необязательно"),
        event.on_input(SetSyncToken),
      ]),
    ]),
    html.div([attribute.class("bundle-actions")], [
      html.button(
        [
          attribute.class("action action-primary"),
          event.on_click(SaveSyncSettings),
        ],
        [html.text("Сохранить на устройстве")],
      ),
      html.button(
        [
          attribute.class("action action-secondary"),
          event.on_click(RefreshSyncStatus),
        ],
        [html.text("Обновить статус")],
      ),
    ]),
    html.p([attribute.class("aside-note")], [
      html.text(
        "Токен хранится в localStorage этого устройства и не показывается повторно. Не вводите общие учётные данные на публичном терминале.",
      ),
    ]),
    case model.sync_note {
      None -> html.div([], [])
      Some(note) ->
        html.div([attribute.class("import-note")], [html.text(note)])
    },
  ])
}

fn context_panel(model: Model) -> Element(Message) {
  case model.form_open {
    True -> new_document_drawer(model)
    False -> context_panel_inner(model)
  }
}

fn context_panel_inner(model: Model) -> Element(Message) {
  html.aside([attribute.class("aside")], [
    html.div([attribute.class("aside-title")], [html.text("Контекст")]),
    html.button(
      [attribute.class("action action-primary"), event.on_click(ToggleForm)],
      [html.text("+ Новый документ")],
    ),
    html.dl([attribute.class("aside-list")], [
      html.div([], [
        html.dt([], [html.text("Документов")]),
        html.dd([], [html.text(int.to_string(list.length(model.documents)))]),
      ]),
      html.div([], [
        html.dt([], [html.text("Роль")]),
        html.dd([], [html.text(role_display_name(model.role_id, model.roles))]),
      ]),
      html.div([], [
        html.dt([], [html.text("Режим")]),
        html.dd([], [
          html.text(case model.offline {
            True -> "автономный"
            False ->
              case model.loading {
                True -> "обновление"
                False -> "подключён"
              }
          }),
        ]),
      ]),
    ]),
    html.details(
      [attribute.class("aside-tech"), attribute.id("fd-aside-tech")],
      [
        html.summary([attribute.class("aside-tech-hdr")], [
          html.text("Настройки и диагностика"),
        ]),
        html.button(
          [
            attribute.class("action action-secondary"),
            event.on_click(GoTo(Sync)),
          ],
          [html.text("Настройки синхронизации")],
        ),
        html.button(
          [
            attribute.class("action action-secondary"),
            event.on_click(ResetDemo),
          ],
          [html.text("Сбросить демо-стенд")],
        ),
        html.button(
          [
            attribute.class("action action-secondary"),
            event.on_click(ExportBundle),
          ],
          [html.text("Экспорт пакета (.fdoc-bundle)")],
        ),
        html.button(
          [
            attribute.class("action action-secondary"),
            event.on_click(ImportBundle),
          ],
          [html.text("Импорт пакета (.fdoc-bundle)")],
        ),
        case model.import_note {
          None -> html.div([], [])
          Some(note) ->
            html.div([attribute.class("import-note")], [html.text(note)])
        },
      ],
    ),
  ])
}

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
