//// FrontierDoc — нативный Lustre-клиент (Спокойное рабочее место).
////
//// MVU-архитектура: Model → update(Message) → view(Model).
//// Бизнес-правила живут в ядре Gleam на сервере; клиент только показывает
//// очередь решений и отправляет команды.

import api
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import keys
import layout
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import sse
import upload

// ─── Model ───────────────────────────────────────────────────────────────────

/// Пресеты формы: 1 клик для проверки турникета 32 фронтиров.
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
}

pub type Model {
  Model(
    documents: List(api.Document),
    meeting: Option(api.Meeting),
    vacations: Option(api.Vacations),
    roles: List(#(String, String)),
    role_id: String,
    selected: Option(String),
    screen: Screen,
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
    storage_adapter: String,
    attachments: List(api.Attachment),
    audit_events: List(String),
    help_open: Bool,
  )
}

pub type Message {
  GotState(Result(api.State, api.ApiError))
  GotMeeting(Result(api.Meeting, api.ApiError))
  GotVacations(Result(api.Vacations, api.ApiError))
  GoTo(Screen)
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
  ApplyPreset(Preset)
  ResetDemo
  GotReset(Result(String, api.ApiError))
  GotAttachments(Result(List(api.Attachment), api.ApiError))
  LoadAttachments(String)
  Key(String)
  ToggleHelp
  AttachFile(String)
  GotUpload(String)
  Reload
  SelectDocument(String)
  CloseDecision
  Decide(doc_id: String, decision: String)
  GotAction(Result(String, api.ApiError))
  SwitchRole(String)
}

// ─── Init / update ───────────────────────────────────────────────────────────

fn init(_) -> #(Model, Effect(Message)) {
  let model =
    Model(
      documents: [],
      meeting: None,
      vacations: None,
      roles: [],
      role_id: "caesar",
      selected: None,
      loading: True,
      error: None,
      action_result: None,
      last_action: None,
      screen: Tasks,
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
      storage_adapter: "ETS",
      attachments: [],
      audit_events: [],
      help_open: False,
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
        roles: state.roles,
        loading: False,
        error: None,
      ),
      effect.none(),
    )

    GotState(Error(err)) -> #(
      Model(..model, loading: False, error: Some(error_text(err))),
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
      Model(..model, action_result: Some(text), loading: True),
      api.load_state(GotState),
    )

    GotAction(Error(err)) -> #(
      Model(..model, error: Some(error_text(err))),
      effect.none(),
    )

    SwitchRole(role_id) -> #(
      Model(..model, role_id: role_id, selected: None),
      effect.none(),
    )

    GoTo(screen) -> #(
      Model(..model, screen: screen, selected: None),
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

    // Пресеты: 1 клик — форма заполнена, турникет проверяется вручную.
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

fn current_doc_id(model: Model) -> String {
  case model.selected {
    Some(id) -> id
    None -> ""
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
          case model.form_open {
            True -> #(Model(..model, form_open: False), effect.none())
            False -> #(Model(..model, selected: None), effect.none())
          }
      }

    Ok(keys.Section(1)) -> #(
      Model(..model, screen: Tasks, selected: None),
      effect.none(),
    )

    Ok(keys.Section(_)) -> #(
      Model(..model, screen: Meetings, selected: None),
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
        form_title: "Приказ о выделении нитки графика на декабрь",
        form_amount: "150000",
      )
    SlopTest -> Model(..model, form_title: "[TBD]", form_amount: "150000")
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
    api.NetworkError -> "Сервер недоступен. Проверьте соединение и повторите."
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
    help_overlay(model),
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
    html.div([attribute.class("brand")], [
      html.strong([], [html.text("FrontierDoc")]),
      html.span([], [html.text("Спокойное рабочее место")]),
    ]),
    html.div([attribute.class("role-switch")], [
      html.span([attribute.class("muted")], [html.text("Роль:")]),
      html.select(
        [event.on_change(SwitchRole)],
        list.map(model.roles, fn(role) {
          let #(id, title) = role
          html.option(
            [attribute.value(id), attribute.selected(id == model.role_id)],
            short_title(title),
          )
        }),
      ),
    ]),
    // Периферийные индикаторы: поток и контур хранилища (Calm UI).
    html.span([attribute.class("sse-indicator")], [
      html.text(sse.status_label(model.sse_status)),
    ]),
    html.span([attribute.class("storage-badge")], [
      html.text("Storage: " <> model.storage_adapter),
    ]),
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

/// Левая панель: очереди по статусу.
fn rail(model: Model) -> Element(Message) {
  let pending =
    list.filter(model.documents, fn(d) { api.needs_action(d.status) })

  let quarantine =
    list.filter(model.documents, fn(d) { d.status == "quarantined" })

  html.nav([attribute.class("rail")], [
    html.div([attribute.class("rail-title")], [html.text("Разделы")]),
    screen_item("Задачи", Tasks, model.screen),
    screen_item("Совещания", Meetings, model.screen),
    screen_item("Отпуска", Vacations, model.screen),
    html.div([attribute.class("rail-sep")], []),
    html.div([attribute.class("rail-title")], [html.text("Очереди")]),
    rail_row("Решения", int.to_string(list.length(pending)), True),
    rail_row("Карантин", int.to_string(list.length(quarantine)), False),
    rail_row("Всего", int.to_string(list.length(model.documents)), False),
  ])
}

fn rail_row(label: String, count: String, active: Bool) -> Element(Message) {
  html.div(
    [
      attribute.class(case active {
        True -> "rail-item active"
        False -> "rail-item"
      }),
    ],
    [
      html.span([], [html.text(label)]),
      html.span([attribute.class("badge")], [html.text(count)]),
    ],
  )
}

/// Центральная область: очередь задач или экран решения.
fn main_area(model: Model) -> Element(Message) {
  case model.screen {
    Meetings -> meetings_screen(model)
    Vacations -> vacations_screen(model)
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

fn screen_item(
  label: String,
  target: Screen,
  current: Screen,
) -> Element(Message) {
  let active = case target, current {
    Tasks, Tasks -> True
    Meetings, Meetings -> True
    Vacations, Vacations -> True
    _, _ -> False
  }

  html.button(
    [
      attribute.class(case active {
        True -> "rail-item active"
        False -> "rail-item"
      }),
      event.on_click(GoTo(target)),
    ],
    [html.text(label)],
  )
}

fn meetings_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Совещания")]),
    html.p([attribute.class("muted")], [
      html.text("Кворум и идемпотентность подтверждений — Фронтир #18."),
    ]),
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
                html.text("Нарушения: " <> string.join(vs, ", ")),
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
              html.div([], [html.text("Заблокировано:")]),
              html.ul(
                [],
                list.map(decision.reason_codes, fn(code) {
                  html.li([], [html.text(code)])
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
                html.text("Нарушения: " <> string.join(vs, ", ")),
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

fn queue_screen(model: Model) -> Element(Message) {
  let actionable =
    model.documents
    |> list.filter(fn(d) { api.needs_action(d.status) })
    |> list.sort(fn(a, b) {
      case string.compare(a.id, b.id) {
        order.Gt -> order.Lt
        other -> other
      }
    })

  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Мои задачи")]),
    html.p([attribute.class("muted")], [
      html.text(
        int.to_string(list.length(actionable))
        <> " "
        <> plural(
          list.length(actionable),
          "решение ждёт",
          "решения ждут",
          "решений ждут",
        )
        <> " вас.",
      ),
    ]),
    case model.error {
      Some(err) ->
        html.div([attribute.class("alert alert-error")], [html.text(err)])
      None -> html.div([], [])
    },
    case model.action_result {
      Some(text) ->
        html.div([attribute.class("alert alert-ok")], [
          html.text("Готово: " <> text),
        ])
      None -> html.div([], [])
    },
    case actionable {
      [] ->
        html.div([attribute.class("empty")], [
          html.text("Очередь пуста — все решения приняты."),
        ])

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
        attribute.placeholder("Приказ о выделении нитки графика"),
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
          attribute.placeholder("Содержательный текст приказа (без [TBD])"),
          event.on_input(SetBody),
        ],
        model.form_body,
      ),
    ]),
    html.label([attribute.class("field")], [
      html.span([], [html.text("Подразделение")]),
      html.select([event.on_change(SetUnit)], [
        html.option([attribute.value("caesar")], "Центральный сенат (Рим)"),
        html.option([attribute.value("agrippa")], "Главное управление (Рим)"),
        html.option([attribute.value("gallia")], "Дирекция Галлия"),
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
        [html.text("Тест: нейрослоп [TBD]")],
      ),
      html.button(
        [attribute.class("preset"), event.on_click(ApplyPreset(LimitTest))],
        [html.text("Тест: лимит 90 млн")],
      ),
    ]),
    html.button(
      [attribute.class("action action-primary"), event.on_click(SubmitDocument)],
      [html.text("Отправить через турникет")],
    ),
    case model.form_result {
      None -> html.div([], [])
      Some(result) ->
        case result.allowed {
          True ->
            html.div([attribute.class("alert alert-ok")], [
              html.text(
                "Пропущено. Документ "
                <> result.doc_id
                <> " отправлен адресатам.",
              ),
            ])
          False ->
            html.div([attribute.class("alert alert-error")], [
              html.div([], [html.text("Заблокировано фронтирами:")]),
              html.ul(
                [],
                list.map(result.reason_codes, fn(code) {
                  html.li([], [html.text(code)])
                }),
              ),
              html.div([attribute.class("hint")], [html.text(result.hint)]),
            ])
        }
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
    html.button(
      [attribute.class("action action-secondary"), event.on_click(ResetDemo)],
      [html.text("Сбросить демо-стенд")],
    ),
    html.dl([attribute.class("aside-list")], [
      html.div([], [
        html.dt([], [html.text("Документов")]),
        html.dd([], [html.text(int.to_string(list.length(model.documents)))]),
      ]),
      html.div([], [
        html.dt([], [html.text("Роль")]),
        html.dd([], [html.text(model.role_id)]),
      ]),
      html.div([], [
        html.dt([], [html.text("Состояние")]),
        html.dd([], [
          html.text(case model.loading {
            True -> "загрузка"
            False -> "актуально"
          }),
        ]),
      ]),
    ]),
    html.p([attribute.class("aside-note")], [
      html.text(
        "Правила проверяются ядром Gleam на сервере: 32 фронтира, 109 шифров.",
      ),
    ]),
  ])
}

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
