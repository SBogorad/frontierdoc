//// УКЛАД (FrontierDoc) — Интерактивный SVG-холст S-16 «Слои влияния» (Волна 2.3 + v3).
//// 100% нативный Gleam + Lustre 5 (0 новых зависимостей в hex и npm):
//// - режим исполнителя ограничен 1–2 хопами от фокусного документа;
//// - переключатель для владельца процесса / методолога на полную схему;
//// - профиль производительности Lustre 5: keyed.namespaced, element.memo, event.throttle, effect.before_paint;
//// - живое подключение к live_crdt_commit.gleam (+0 WAL при редактировании, +1 WAL при коммите, приоритет ручной правки человека при коллизии).

import frontierdoc_shared_contracts/action_cards.{
  type ImpactLevel, ComplianceGateImpact, DirectImpact, DownstreamImpact,
}
import frontierdoc_shared_contracts/canonical_jcs.{JcsObject, JcsString}
import frontierdoc_shared_contracts/external_agent.{HumanUser}
import frontierdoc_shared_contracts/live_crdt_commit.{
  type LiveSessionState, type S16ConflictResolution, LiveSessionState,
  UpdateBlock, apply_live_crdt_op, commit_live_session, init_live_session,
  record_s16_manual_override, resolve_s16_collision,
}
import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/element/svg
import lustre/event

pub const executor_max_hops = 2

pub const hover_throttle_ms = 80

pub const click_throttle_ms = 100

const default_base_rev_hex = "1111111111111111111111111111111111111111111111111111111111111111"

const default_commit_digest_hex = "2222222222222222222222222222222222222222222222222222222222222222"

pub type CanvasRoleMode {
  ExecutorMode
  MethodologistMode
}

pub type CanvasNode {
  CanvasNode(
    node_id: String,
    title_ru: String,
    impact_level: ImpactLevel,
    has_human_gate: Bool,
    x: Int,
    y: Int,
  )
}

pub type CanvasEdge {
  CanvasEdge(edge_id: String, from_id: String, to_id: String, label_ru: String)
}

pub type Model {
  Model(
    focus_node_id: String,
    role_mode: CanvasRoleMode,
    nodes: List(CanvasNode),
    edges: List(CanvasEdge),
    selected_node_id: Option(String),
    hovered_node_id: Option(String),
    zoom_percent: Int,
    viewport_synced: Bool,
    live_session: LiveSessionState,
    last_collision: Option(S16ConflictResolution),
    live_notice_ru: Option(String),
  )
}

pub type Msg {
  ToggleRoleMode
  FocusNode(String)
  SelectNode(String)
  HoverNode(String)
  ZoomIn
  ZoomOut
  ViewportSynced
  ApplyLiveCanvasEdit(String)
  CommitLiveCanvasSession
  SimulateS16AutoImportCollision(
    field_key: String,
    human_val: String,
    auto_val: String,
  )
}

fn default_live_session(focus_node_id: String) -> LiveSessionState {
  case init_live_session(focus_node_id, default_base_rev_hex, 0) {
    Ok(sess) -> sess
    Error(_) ->
      LiveSessionState(
        doc_id: focus_node_id,
        base_revision_sha256: default_base_rev_hex,
        pending_ops_count: 0,
        wal_entries_count: 0,
        last_wal_canonical_jcs: None,
        s16_overrides: [],
      )
  }
}

pub fn initial_model(
  focus_node_id: String,
  nodes: List(CanvasNode),
  edges: List(CanvasEdge),
) -> Model {
  Model(
    focus_node_id: focus_node_id,
    role_mode: ExecutorMode,
    nodes: nodes,
    edges: edges,
    selected_node_id: Some(focus_node_id),
    hovered_node_id: None,
    zoom_percent: 100,
    viewport_synced: False,
    live_session: default_live_session(focus_node_id),
    last_collision: None,
    live_notice_ru: None,
  )
}

/// Полный эталонный граф S-16 для живой вкладки «Схема процесса» (>= 20 SVG-элементов даже в 2-хоп режиме).
pub fn default_s16_model() -> Model {
  let nodes = [
    CanvasNode("DOC-S01-2026-0042", "Приказ о пилоте", DirectImpact, False, 20, 150),
    CanvasNode("S16-LEGAL-01", "Юридическая виза", ComplianceGateImpact, True, 220, 40),
    CanvasNode("S16-DLP-02", "Проверка 152-ФЗ", ComplianceGateImpact, True, 220, 150),
    CanvasNode("S16-GROUP-03", "Права группы", DirectImpact, False, 220, 260),
    CanvasNode("S16-BUDGET-04", "Согласование сметы", DownstreamImpact, True, 440, 40),
    CanvasNode("S16-REG-05", "Регистрация в СЭД", DownstreamImpact, True, 440, 150),
    CanvasNode("S16-ARCHIVE-06", "Архивное хранение", DownstreamImpact, False, 660, 150),
  ]
  let edges = [
    CanvasEdge("e1", "DOC-S01-2026-0042", "S16-LEGAL-01", "на проверку"),
    CanvasEdge("e2", "DOC-S01-2026-0042", "S16-DLP-02", "контроль ПДн"),
    CanvasEdge("e3", "DOC-S01-2026-0042", "S16-GROUP-03", "доступ"),
    CanvasEdge("e4", "S16-LEGAL-01", "S16-BUDGET-04", "после визы"),
    CanvasEdge("e5", "S16-DLP-02", "S16-REG-05", "реестр"),
    CanvasEdge("e6", "S16-GROUP-03", "S16-REG-05", "подтверждение"),
    CanvasEdge("e7", "S16-REG-05", "S16-ARCHIVE-06", "в архив"),
  ]
  initial_model("DOC-S01-2026-0042", nodes, edges)
}

fn schedule_before_paint_sync() -> Effect(Msg) {
  effect.before_paint(fn(dispatch, _root) { dispatch(ViewportSynced) })
}

pub fn init(initial: Model) -> #(Model, Effect(Msg)) {
  #(initial, schedule_before_paint_sync())
}

/// Вычисляет минимальное число шагов (хопов) от фокусного узла по неориентированным рёбрам.
pub fn compute_hop_distances(
  focus_id: String,
  edges: List(CanvasEdge),
) -> Dict(String, Int) {
  let initial_dists = dict.from_list([#(focus_id, 0)])
  bfs_expand([focus_id], initial_dists, edges)
}

fn bfs_expand(
  frontier: List(String),
  dists: Dict(String, Int),
  edges: List(CanvasEdge),
) -> Dict(String, Int) {
  case frontier {
    [] -> dists
    [current, ..rest] -> {
      let current_dist = case dict.get(dists, current) {
        Ok(d) -> d
        Error(_) -> 0
      }
      let neighbors = direct_neighbors(current, edges)
      let #(next_dists, next_queue) =
        list.fold(neighbors, #(dists, rest), fn(acc, neighbor) {
          let #(acc_dists, acc_q) = acc
          case dict.has_key(acc_dists, neighbor) {
            True -> acc
            False -> #(
              dict.insert(acc_dists, neighbor, current_dist + 1),
              list.append(acc_q, [neighbor]),
            )
          }
        })
      bfs_expand(next_queue, next_dists, edges)
    }
  }
}

fn direct_neighbors(node_id: String, edges: List(CanvasEdge)) -> List(String) {
  list.filter_map(edges, fn(edge) {
    case edge.from_id == node_id, edge.to_id == node_id {
      True, _ -> Ok(edge.to_id)
      _, True -> Ok(edge.from_id)
      False, False -> Error(Nil)
    }
  })
}

/// Узлы, видимые в текущем режиме (в режиме исполнителя строго <= 2 хопа от фокуса).
pub fn visible_nodes(model: Model) -> List(CanvasNode) {
  case model.role_mode {
    MethodologistMode -> model.nodes
    ExecutorMode -> {
      let dists = compute_hop_distances(model.focus_node_id, model.edges)
      list.filter(model.nodes, fn(node) {
        case dict.get(dists, node.node_id) {
          Ok(hop) -> hop <= executor_max_hops
          Error(_) -> False
        }
      })
    }
  }
}

/// Связи, оба конца которых видимы на холсте.
pub fn visible_edges(
  model: Model,
  shown_nodes: List(CanvasNode),
) -> List(CanvasEdge) {
  let visible_ids = list.map(shown_nodes, fn(n) { n.node_id })
  list.filter(model.edges, fn(edge) {
    list.contains(visible_ids, edge.from_id)
    && list.contains(visible_ids, edge.to_id)
  })
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ToggleRoleMode -> {
      let next_mode = case model.role_mode {
        ExecutorMode -> MethodologistMode
        MethodologistMode -> ExecutorMode
      }
      #(
        Model(..model, role_mode: next_mode, viewport_synced: False),
        schedule_before_paint_sync(),
      )
    }

    FocusNode(node_id) -> #(
      Model(
        ..model,
        focus_node_id: node_id,
        selected_node_id: Some(node_id),
        viewport_synced: False,
      ),
      schedule_before_paint_sync(),
    )

    SelectNode(node_id) -> #(
      Model(..model, selected_node_id: Some(node_id)),
      effect.none(),
    )

    HoverNode(node_id) -> #(
      Model(..model, hovered_node_id: Some(node_id)),
      effect.none(),
    )

    ZoomIn -> {
      let next_zoom = case model.zoom_percent + 15 > 160 {
        True -> 160
        False -> model.zoom_percent + 15
      }
      #(
        Model(..model, zoom_percent: next_zoom, viewport_synced: False),
        schedule_before_paint_sync(),
      )
    }

    ZoomOut -> {
      let next_zoom = case model.zoom_percent - 15 < 60 {
        True -> 60
        False -> model.zoom_percent - 15
      }
      #(
        Model(..model, zoom_percent: next_zoom, viewport_synced: False),
        schedule_before_paint_sync(),
      )
    }

    ViewportSynced -> #(Model(..model, viewport_synced: True), effect.none())

    ApplyLiveCanvasEdit(note) -> {
      let next_session =
        apply_live_crdt_op(
          model.live_session,
          UpdateBlock(block_id: model.focus_node_id, text: note),
        )
      #(
        Model(
          ..model,
          live_session: next_session,
          live_notice_ru: Some(
            "Правка схемы в буфере (+0 записей в журнал, ожидают фиксации: "
            <> int.to_string(next_session.pending_ops_count)
            <> ").",
          ),
        ),
        effect.none(),
      )
    }

    CommitLiveCanvasSession -> {
      let payload =
        JcsObject([
          #("doc_id", JcsString(model.live_session.doc_id)),
          #("focus_node", JcsString(model.focus_node_id)),
        ])
      case
        commit_live_session(
          model.live_session,
          default_commit_digest_hex,
          payload,
          HumanUser,
          "u-owner",
        )
      {
        Ok(#(next_session, receipt)) -> #(
          Model(
            ..model,
            live_session: next_session,
            live_notice_ru: Some(
              "Изменения схемы зафиксированы в журнале (+1 запись, всего: "
              <> int.to_string(receipt.wal_entries_after)
              <> ").",
            ),
          ),
          effect.none(),
        )
        Error(_) -> #(
          Model(
            ..model,
            live_notice_ru: Some("Нет несохранённых правок схемы для фиксации."),
          ),
          effect.none(),
        )
      }
    }

    SimulateS16AutoImportCollision(field_key, human_val, auto_val) -> {
      let next_rev = list.length(model.live_session.s16_overrides) + 1
      case resolve_s16_collision(field_key, human_val, auto_val, next_rev) {
        Ok(resolution) -> {
          let next_session =
            record_s16_manual_override(model.live_session, resolution)
          #(
            Model(
              ..model,
              live_session: next_session,
              last_collision: Some(resolution),
              live_notice_ru: Some(
                "Коллизия автоимпорта: сохранён приоритет ручной правки человека («"
                <> resolution.active_value
                <> "»), доступно сравнение с автоимпортом.",
              ),
            ),
            effect.none(),
          )
        }
        Error(_) -> #(model, effect.none())
      }
    }
  }
}

fn find_node(nodes: List(CanvasNode), target_id: String) -> Option(CanvasNode) {
  case list.find(nodes, fn(n) { n.node_id == target_id }) {
    Ok(found) -> Some(found)
    Error(_) -> None
  }
}

fn node_fill(node: CanvasNode, is_focus: Bool) -> String {
  case is_focus {
    True -> "#eef2ff"
    False ->
      case node.impact_level {
        DirectImpact -> "#f0fdf4"
        DownstreamImpact -> "#f8fafc"
        ComplianceGateImpact -> "#fff7ed"
      }
  }
}

fn node_stroke(node: CanvasNode, is_selected: Bool) -> String {
  case is_selected {
    True -> "#1d4ed8"
    False ->
      case node.impact_level {
        DirectImpact -> "#15803d"
        DownstreamImpact -> "#64748b"
        ComplianceGateImpact -> "#c2410c"
      }
  }
}

fn hop_label_ru(hop: Option(Int)) -> String {
  case hop {
    Some(0) -> "Фокусный документ"
    Some(1) -> "1 шаг влияния"
    Some(2) -> "2 шага влияния"
    Some(n) -> int.to_string(n) <> " шага (полная схема)"
    None -> "Отдельный контур"
  }
}

fn view_svg_graph(
  focus_id: String,
  selected_id: Option(String),
  shown_nodes: List(CanvasNode),
  shown_edges: List(CanvasEdge),
  dists: Dict(String, Int),
  zoom_percent: Int,
) -> Element(Msg) {
  let keyed_edges =
    list.filter_map(shown_edges, fn(edge) {
      case
        find_node(shown_nodes, edge.from_id),
        find_node(shown_nodes, edge.to_id)
      {
        Some(from_node), Some(to_node) ->
          Ok(#(
            edge.edge_id,
            svg.line([
              attribute.attribute("x1", int.to_string(from_node.x + 80)),
              attribute.attribute("y1", int.to_string(from_node.y + 28)),
              attribute.attribute("x2", int.to_string(to_node.x + 80)),
              attribute.attribute("y2", int.to_string(to_node.y + 28)),
              attribute.attribute("stroke", "#94a3b8"),
              attribute.attribute("stroke-width", "2"),
              attribute.attribute("data-s16-edge", edge.edge_id),
            ]),
          ))
        _, _ -> Error(Nil)
      }
    })

  let keyed_nodes =
    list.map(shown_nodes, fn(node) {
      let is_focus = node.node_id == focus_id
      let is_selected = selected_id == Some(node.node_id)
      let hop_str = case dict.get(dists, node.node_id) {
        Ok(d) -> int.to_string(d)
        Error(_) -> "full"
      }
      #(
        node.node_id,
        svg.g(
          [
            attribute.attribute("data-s16-node", node.node_id),
            attribute.attribute("data-s16-hop", hop_str),
            event.throttle(
              event.on_click(SelectNode(node.node_id)),
              click_throttle_ms,
            ),
            event.throttle(
              event.on_mouse_enter(HoverNode(node.node_id)),
              hover_throttle_ms,
            ),
          ],
          [
            svg.rect([
              attribute.attribute("x", int.to_string(node.x)),
              attribute.attribute("y", int.to_string(node.y)),
              attribute.attribute("width", "160"),
              attribute.attribute("height", "56"),
              attribute.attribute("rx", "10"),
              attribute.attribute("fill", node_fill(node, is_focus)),
              attribute.attribute("stroke", node_stroke(node, is_selected)),
              attribute.attribute("stroke-width", case is_selected {
                True -> "3"
                False -> "1.5"
              }),
            ]),
            case node.has_human_gate {
              True ->
                svg.circle([
                  attribute.attribute("cx", int.to_string(node.x + 146)),
                  attribute.attribute("cy", int.to_string(node.y + 14)),
                  attribute.attribute("r", "6"),
                  attribute.attribute("fill", "#ea580c"),
                ])
              False -> element.none()
            },
            svg.text(
              [
                attribute.attribute("x", int.to_string(node.x + 12)),
                attribute.attribute("y", int.to_string(node.y + 33)),
                attribute.attribute("fill", "#0f172a"),
                attribute.attribute("font-size", "12"),
              ],
              node.title_ru,
            ),
          ],
        ),
      )
    })

  svg.svg(
    [
      attribute.class("fd-s16-svg"),
      attribute.attribute("viewBox", "0 0 840 360"),
      attribute.attribute("role", "img"),
      attribute.attribute("aria-label", "Схема слоёв влияния документа"),
      attribute.attribute("data-zoom-percent", int.to_string(zoom_percent)),
    ],
    [
      keyed.namespaced(
        svg.namespace,
        "g",
        [attribute.attribute("data-s16-layer", "edges")],
        keyed_edges,
      ),
      keyed.namespaced(
        svg.namespace,
        "g",
        [attribute.attribute("data-s16-layer", "nodes")],
        keyed_nodes,
      ),
    ],
  )
}

pub fn view(model: Model) -> Element(Msg) {
  let dists = compute_hop_distances(model.focus_node_id, model.edges)
  let shown_nodes = visible_nodes(model)
  let shown_edges = visible_edges(model, shown_nodes)
  let mode_wire = case model.role_mode {
    ExecutorMode -> "executor_1_2_hops"
    MethodologistMode -> "methodologist_full"
  }
  let toggle_label = case model.role_mode {
    ExecutorMode -> "Показать полную схему"
    MethodologistMode -> "Свернуть до 1–2 шагов"
  }
  let selected_node = case model.selected_node_id {
    Some(id) -> find_node(shown_nodes, id)
    None -> None
  }

  html.section(
    [
      attribute.class("fd-card fd-s16-canvas"),
      attribute.attribute("data-wave2-3-module", "s16_impact_canvas"),
      attribute.attribute("data-canvas-mode", mode_wire),
      attribute.attribute(
        "data-visible-nodes",
        int.to_string(list.length(shown_nodes)),
      ),
      attribute.attribute(
        "data-pending-ops",
        int.to_string(model.live_session.pending_ops_count),
      ),
      attribute.attribute(
        "data-wal-entries",
        int.to_string(model.live_session.wal_entries_count),
      ),
      attribute.attribute(
        "data-viewport-synced",
        case model.viewport_synced {
          True -> "1"
          False -> "0"
        },
      ),
    ],
    [
      html.div([attribute.class("fd-card-head")], [
        html.h2([attribute.class("fd-card-title")], [
          html.text("Слои влияния процесса"),
        ]),
        html.div([attribute.class("fd-btn-row")], [
          html.span([attribute.class("fd-badge")], [
            html.text(case model.role_mode {
              ExecutorMode -> "Режим исполнителя · 1–2 шага"
              MethodologistMode -> "Режим владельца процесса · полная схема"
            }),
          ]),
          html.span([attribute.class("fd-badge fd-badge-ok")], [
            html.text(
              "Буфер правок: "
              <> int.to_string(model.live_session.pending_ops_count)
              <> " · Записей журнала: "
              <> int.to_string(model.live_session.wal_entries_count),
            ),
          ]),
        ]),
      ]),
      html.div([attribute.class("fd-hg-actions")], [
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn fd-btn-primary"),
            attribute.attribute("data-primary-action", "1"),
            attribute.attribute("data-toggle-s16-mode", "1"),
            event.on_click(ToggleRoleMode),
          ],
          [html.text(toggle_label)],
        ),
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn fd-btn-quiet"),
            attribute.attribute("data-s16-zoom-in", "1"),
            event.throttle(event.on_click(ZoomIn), click_throttle_ms),
          ],
          [html.text("Крупнее")],
        ),
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn fd-btn-quiet"),
            attribute.attribute("data-s16-zoom-out", "1"),
            event.throttle(event.on_click(ZoomOut), click_throttle_ms),
          ],
          [html.text("Мельче")],
        ),
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn fd-btn-quiet"),
            attribute.attribute("data-s16-live-edit", "1"),
            event.on_click(ApplyLiveCanvasEdit("Уточнение связи узла")),
          ],
          [html.text("Правка схемы (+0 WAL)")],
        ),
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn"),
            attribute.attribute("data-s16-live-commit", "1"),
            attribute.disabled(model.live_session.pending_ops_count == 0),
            event.on_click(CommitLiveCanvasSession),
          ],
          [html.text("Зафиксировать в журнал (+1 WAL)")],
        ),
      ]),
      case model.live_notice_ru {
        None -> element.none()
        Some(note) ->
          html.p(
            [
              attribute.class("fd-notice"),
              attribute.attribute("data-s16-live-notice", "1"),
            ],
            [html.text(note)],
          )
      },
      html.div([attribute.class("fd-s16-svg-wrap")], [
        element.memo(
          [
            element.ref(model.focus_node_id),
            element.ref(model.role_mode),
            element.ref(model.zoom_percent),
            element.ref(model.selected_node_id),
          ],
          fn() {
            view_svg_graph(
              model.focus_node_id,
              model.selected_node_id,
              shown_nodes,
              shown_edges,
              dists,
              model.zoom_percent,
            )
          },
        ),
      ]),
      case selected_node {
        None -> element.none()
        Some(node) -> {
          let hop_opt = case dict.get(dists, node.node_id) {
            Ok(d) -> Some(d)
            Error(_) -> None
          }
          html.aside(
            [
              attribute.class("fd-card fd-s16-inspector"),
              attribute.attribute("data-s16-inspector", node.node_id),
            ],
            [
              html.strong([], [html.text(node.title_ru)]),
              html.p([], [html.text("Слой: " <> hop_label_ru(hop_opt))]),
              case node.has_human_gate {
                True ->
                  html.p([], [
                    html.text(
                      "На этом шаге требуется проверка и подпись человека (63-ФЗ).",
                    ),
                  ])
                False -> element.none()
              },
              case node.node_id == model.focus_node_id {
                True -> element.none()
                False ->
                  html.button(
                    [
                      attribute.type_("button"),
                      attribute.class("fd-btn fd-btn-quiet"),
                      attribute.attribute("data-focus-selected-node", "1"),
                      event.on_click(FocusNode(node.node_id)),
                    ],
                    [html.text("Сделать фокусным")],
                  )
              },
            ],
          )
        }
      },
    ],
  )
}
