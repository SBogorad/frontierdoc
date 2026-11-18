//// Нативный Lustre-клиент FrontierDoc: «Спокойное рабочее место».
//// MVU + эффекты; бизнес-правила остаются в Gleam-фронтирах на сервере.

import gleam/int
import gleam/list
import lustre
import lustre/attribute
import lustre/effect
import lustre/element
import lustre/element/html
import lustre/event

pub type Role {
  Approver
  Registrar
  Signer
  Secretary
  Manager
}

pub type Screen {
  Tasks
  Decision
  Processes
  Search
  Observe
}

pub type Filter {
  All
  Urgent
  Signature
  Remarks
}

pub type Task {
  Task(
    number: String,
    title: String,
    rk: String,
    amount: String,
    step: String,
    deadline: String,
    urgent: Bool,
  )
}

pub type Model {
  Model(
    role: Role,
    screen: Screen,
    tasks: List(Task),
    filter: Filter,
    selected: Int,
    palette_open: Bool,
    query: String,
    approved: Bool,
  )
}

pub type Message {
  GoTo(Screen)
  SelectTask(Int)
  SetFilter(Filter)
  TogglePalette
  ClosePalette
  SetQuery(String)
  SwitchRole
  Approve
  KeyDown(String)
}

fn role_label(role: Role) -> String {
  case role {
    Approver -> "Согласующий"
    Registrar -> "Регистратор"
    Signer -> "Подписант (УКЭП/МЧД)"
    Secretary -> "Секретарь"
    Manager -> "Руководитель / HR"
  }
}

fn next_role(role: Role) -> Role {
  case role {
    Approver -> Registrar
    Registrar -> Signer
    Signer -> Secretary
    Secretary -> Manager
    Manager -> Approver
  }
}

fn sample_tasks() -> List(Task) {
  [
    Task(
      number: "1",
      title: "Распоряжение о лимите пропускной способности",
      rk: "ДИ-406-709-А · v2",
      amount: "420 000 ₽",
      step: "Шаг 3 из 5",
      deadline: "до 19.11 · 18 ч",
      urgent: True,
    ),
    Task(
      number: "2",
      title: "Служебная записка о переназначении",
      rk: "СЗ-118-22",
      amount: "12 400 ₽",
      step: "Шаг 2 из 4",
      deadline: "2 дня",
      urgent: False,
    ),
    Task(
      number: "3",
      title: "Договор поставки оборудования СЦБ",
      rk: "CIM-RID-709-B",
      amount: "185 000 ₽",
      step: "Шаг 4 из 5",
      deadline: "до 19.11",
      urgent: True,
    ),
    Task(
      number: "4",
      title: "Протокол совещания по лимитам — ознакомление",
      rk: "Протокол 12/2026",
      amount: "5 поручений",
      step: "Шаг 5 из 5",
      deadline: "срок 3 дня",
      urgent: False,
    ),
  ]
}

fn init(_arguments) {
  #(
    Model(
      role: Approver,
      screen: Tasks,
      tasks: sample_tasks(),
      filter: All,
      selected: 0,
      palette_open: False,
      query: "",
      approved: False,
    ),
    effect.none(),
  )
}

fn update(model: Model, message: Message) {
  case message {
    GoTo(screen) -> #(
      Model(..model, screen: screen, palette_open: False),
      effect.none(),
    )
    SelectTask(index) -> #(Model(..model, selected: index), effect.none())
    SetFilter(filter) -> #(Model(..model, filter: filter), effect.none())
    TogglePalette -> #(
      Model(..model, palette_open: !model.palette_open),
      effect.none(),
    )
    ClosePalette -> #(Model(..model, palette_open: False), effect.none())
    SetQuery(query) -> #(Model(..model, query: query), effect.none())
    SwitchRole -> #(Model(..model, role: next_role(model.role)), effect.none())
    Approve -> #(Model(..model, approved: True), effect.none())
    KeyDown(key) ->
      case key {
        "Escape" -> #(Model(..model, palette_open: False), effect.none())
        "j" -> #(
          Model(..model, selected: int.min(model.selected + 1, 3)),
          effect.none(),
        )
        "k" -> #(
          Model(..model, selected: int.max(model.selected - 1, 0)),
          effect.none(),
        )
        "1" -> #(Model(..model, screen: Tasks), effect.none())
        "2" -> #(Model(..model, screen: Search), effect.none())
        "3" -> #(Model(..model, screen: Processes), effect.none())
        "4" -> #(Model(..model, screen: Observe), effect.none())
        _ -> #(model, effect.none())
      }
  }
}

fn zone(name: String) -> attribute.Attribute(Message) {
  attribute.data("zone", name)
}

fn view_header(model: Model) -> element.Element(Message) {
  html.header([attribute.class("header")], [
    html.div([attribute.class("brand")], [
      html.strong([], [element.text("FrontierDoc")]),
      html.span([], [
        element.text("Спокойное рабочее место · " <> role_label(model.role)),
      ]),
    ]),
    html.button([attribute.class("header-btn"), event.on_click(TogglePalette)], [
      element.text("⌕ Поиск и команды"),
    ]),
    html.button(
      [attribute.class("header-btn"), event.on_click(GoTo(Processes))],
      [element.text("🔔 3")],
    ),
  ])
}

fn nav_button(
  label: String,
  target: Screen,
  current: Screen,
) -> element.Element(Message) {
  let active = case target == current {
    True -> "page"
    False -> "false"
  }
  html.button(
    [
      attribute.class("rail-btn"),
      attribute.attribute("aria-current", active),
      attribute.title(label),
      event.on_click(GoTo(target)),
    ],
    [element.text(label)],
  )
}

fn view_rail(model: Model) -> element.Element(Message) {
  html.nav([attribute.class("rail"), zone("1")], [
    nav_button("▤", Tasks, model.screen),
    nav_button("⌕", Search, model.screen),
    nav_button("▦", Processes, model.screen),
    nav_button("◈", Observe, model.screen),
    html.button(
      [
        attribute.class("rail-btn"),
        attribute.title("Сменить роль"),
        event.on_click(SwitchRole),
      ],
      [element.text("♙")],
    ),
  ])
}

fn filter_chip(
  label: String,
  value: Filter,
  current: Filter,
) -> element.Element(Message) {
  let pressed = case value == current {
    True -> "true"
    False -> "false"
  }
  html.button(
    [
      attribute.class("chip"),
      attribute.attribute("aria-pressed", pressed),
      event.on_click(SetFilter(value)),
    ],
    [element.text(label)],
  )
}

fn visible_tasks(model: Model) -> List(Task) {
  case model.filter {
    All -> model.tasks
    Urgent -> list.filter(model.tasks, fn(t) { t.urgent })
    Signature -> list.filter(model.tasks, fn(t) { t.rk == "CIM-RID-709-B" })
    Remarks -> list.filter(model.tasks, fn(t) { t.rk == "Протокол 12/2026" })
  }
}

fn task_row(index: Int, task: Task, selected: Int) -> element.Element(Message) {
  let is_selected = case index == selected {
    True -> "true"
    False -> "false"
  }
  html.button(
    [
      attribute.class("task"),
      attribute.attribute("aria-selected", is_selected),
      event.on_click(SelectTask(index)),
    ],
    [
      html.div([attribute.class("task-title")], [element.text(task.title)]),
      html.div([attribute.class("task-meta")], [
        element.text(task.rk <> " · " <> task.amount <> " · " <> task.step),
      ]),
      html.div([attribute.class("task-next")], [
        element.text("Следующее действие: согласовать  Открыть решение →"),
      ]),
    ],
  )
}

fn tasks_view(model: Model) -> element.Element(Message) {
  html.section([attribute.class("view")], [
    html.h1([], [element.text("Мои задачи")]),
    html.p([attribute.class("sub")], [
      element.text("7 решений ждут вас. Отсортировано по сроку."),
    ]),
    html.div([attribute.class("chips")], [
      filter_chip("Все 7", All, model.filter),
      filter_chip("Срочно 3", Urgent, model.filter),
      filter_chip("Подпись 2", Signature, model.filter),
      filter_chip("Замечания 2", Remarks, model.filter),
    ]),
    html.div([attribute.class("task-list")], [
      element.fragment(
        list.index_map(visible_tasks(model), fn(task, index) {
          task_row(index, task, model.selected)
        }),
      ),
    ]),
  ])
}

fn view_context(model: Model) -> element.Element(Message) {
  let selected_task = case list.first(list.drop(model.tasks, model.selected)) {
    Ok(task) -> task
    Error(_) -> Task("—", "Задача не выбрана", "—", "—", "—", "—", False)
  }
  let hidden_attr = case model.screen == Tasks {
    True -> []
    False -> [attribute.attribute("hidden", "true")]
  }
  html.aside([attribute.class("context"), zone("3"), ..hidden_attr], [
    html.h2([], [element.text("КОНТЕКСТ")]),
    html.h3([], [element.text(selected_task.title)]),
    html.div([attribute.class("kv")], [
      element.text("Статус: на согласовании · SLA " <> selected_task.deadline),
    ]),
    html.div([attribute.class("kv")], [element.text("РК: " <> selected_task.rk)]),
    html.div([attribute.class("kv")], [
      element.text("Сумма: " <> selected_task.amount),
    ]),
    html.button([attribute.class("link"), event.on_click(GoTo(Decision))], [
      element.text("Открыть решение →"),
    ]),
  ])
}

fn decision_view(model: Model) -> element.Element(Message) {
  html.section([attribute.class("view")], [
    html.div([attribute.class("actions")], [
      html.button([attribute.class("link"), event.on_click(GoTo(Tasks))], [
        element.text("← Мои задачи"),
      ]),
      html.span([attribute.class("pill")], [
        element.text("РК ДИ-406-709-А · v2"),
      ]),
    ]),
    html.div([attribute.class("decision")], [
      html.article([attribute.class("doc")], [
        html.h3([], [element.text("РАСПОРЯЖЕНИЕ ЦАУ № 709/р")]),
        html.p([], [
          element.text(
            "Утвердить лимит пропускной способности в размере 420 000 ₽ на IV квартал 2026 года.",
          ),
        ]),
      ]),
      html.aside([attribute.class("checks"), zone("3")], [
        html.h2([], [element.text("МАРШРУТ · 3 из 5")]),
        html.p([], [
          element.text(
            "✓ Регистрация  ✓ Юрпроверка  ● Вы  ○ Подпись  ○ Рассылка",
          ),
        ]),
        html.h2([], [element.text("ПРОВЕРКИ")]),
        html.p([], [
          element.text(
            "✓ Реквизиты РК  ✓ Бюджет  ✓ МЧД 003  ✓ Legal Hold  ✓ Штамп времени",
          ),
        ]),
      ]),
    ]),
    html.div([attribute.class("decision-actions")], [
      html.button([attribute.class("primary"), event.on_click(Approve)], [
        element.text(case model.approved {
          True -> "✓ Согласовано"
          False -> "Согласовать"
        }),
      ]),
      html.button([attribute.class("secondary")], [element.text("Замечания")]),
      html.button([attribute.class("secondary")], [element.text("Вернуть")]),
    ]),
  ])
}

fn processes_view(_model: Model) -> element.Element(Message) {
  html.section([attribute.class("view")], [
    html.h1([], [element.text("Процессы")]),
    html.p([attribute.class("sub")], [
      element.text("Совещания, поручения и график замещений — на одном экране"),
    ]),
    html.button([attribute.class("primary"), event.on_click(GoTo(Observe))], [
      element.text("Сформировать .docx списка участников"),
    ]),
  ])
}

fn search_view(_model: Model) -> element.Element(Message) {
  html.section([attribute.class("view")], [
    html.h1([], [element.text("Поиск")]),
    html.p([attribute.class("sub")], [
      element.text("Фасетный поиск по РК, типу, автору, статусу"),
    ]),
  ])
}

fn observe_view(_model: Model) -> element.Element(Message) {
  html.section([attribute.class("view")], [
    html.h1([], [element.text("Наблюдение")]),
    html.p([attribute.class("sub")], [
      element.text("24/24 фронтира · 106 шифров · 0 инцидентов"),
    ]),
  ])
}

fn view_main(model: Model) -> element.Element(Message) {
  html.main([attribute.class("main"), zone("2")], [
    case model.screen {
      Tasks -> tasks_view(model)
      Decision -> decision_view(model)
      Processes -> processes_view(model)
      Search -> search_view(model)
      Observe -> observe_view(model)
    },
  ])
}

fn command_button(label: String, target: Screen) -> element.Element(Message) {
  html.button([attribute.class("cmd"), event.on_click(GoTo(target))], [
    element.text(label),
  ])
}

fn view_palette(model: Model) -> element.Element(Message) {
  let commands = [
    #("Создать распоряжение / РК", Tasks),
    #("Открыть РК ДИ-406-709-А", Decision),
    #("Согласовать задачу", Decision),
    #("Сформировать .docx списка участников", Processes),
    #("Открыть график отпусков", Processes),
    #("Состояние 24 фронтиров", Observe),
  ]
  html.div([attribute.class("overlay"), event.on_click(ClosePalette)], [
    html.div([attribute.class("palette")], [
      html.input([
        attribute.placeholder("Введите команду или номер РК…"),
        attribute.value(model.query),
        event.on_input(SetQuery),
      ]),
      html.ul(
        [],
        list.map(commands, fn(entry) {
          html.li([], [command_button(entry.0, entry.1)])
        }),
      ),
    ]),
  ])
}

pub fn view(model: Model) -> element.Element(Message) {
  html.div([attribute.class("app"), event.on_keydown(KeyDown)], [
    view_header(model),
    html.div([attribute.class("shell")], [
      view_rail(model),
      view_main(model),
      view_context(model),
    ]),
    case model.palette_open {
      True -> view_palette(model)
      False -> element.none()
    },
  ])
}

pub fn main() {
  let app = lustre.application(init, update, view)
  let assert Ok(_) = lustre.start(app, "#app", Nil)
  Nil
}
