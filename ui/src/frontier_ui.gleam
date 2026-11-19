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
import lustre
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/event
import sse

// ─── Model ───────────────────────────────────────────────────────────────────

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
  )
}

pub type Message {
  GotState(Result(api.State, api.ApiError))
  GotMeeting(Result(api.Meeting, api.ApiError))
  GotVacations(Result(api.Vacations, api.ApiError))
  GoTo(Screen)
  SseFrame(String)
  SseStatus(String)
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
    )

  #(
    model,
    effect.batch([
      api.load_state(GotState),
      api.load_meeting(GotMeeting),
      api.load_vacations(GotVacations),
      subscribe_sse(),
    ]),
  )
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
      main_area(model),
      context_panel(model),
    ]),
  ])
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
    // Периферийный индикатор потока (Calm UI: без модалок и всплытий).
    html.span([attribute.class("sse-indicator")], [
      html.text(sse.status_label(model.sse_status)),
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

fn vacations_screen(model: Model) -> Element(Message) {
  html.main([attribute.class("main")], [
    html.h1([attribute.class("h1")], [html.text("Отпуска и замещения")]),
    html.p([attribute.class("muted")], [
      html.text(
        "Пересечения интервалов и готовность замещающего — Фронтир #25.",
      ),
    ]),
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
fn decision_screen(_model: Model, doc: api.Document) -> Element(Message) {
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
fn context_panel(model: Model) -> Element(Message) {
  html.aside([attribute.class("aside")], [
    html.div([attribute.class("aside-title")], [html.text("Контекст")]),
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
