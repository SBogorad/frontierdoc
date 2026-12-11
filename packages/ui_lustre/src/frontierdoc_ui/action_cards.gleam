//// УКЛАД (FrontierDoc) — Типизированные интерактивные карточки ActionCard (Generative UI, Эгида §4).
//// Строго типизированный ADT на Gleam + Lustre 5:
//// - 0 сырого HTML (нет innerHTML / raw HTML);
//// - жёсткий запрет автоподписи по 63-ФЗ / МЧД 003 на уровне типов и декодера;
//// - готов к перепривязке на frontierdoc_shared_contracts/action_cards без конфликтов.

import frontierdoc_shared_contracts/preview.{type PreviewDiff, PreviewDiff}
import gleam/dynamic/decode
import gleam/int
import gleam/list
import lustre/attribute
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/event

pub type ActionCard {
  S01DraftCard(
    card_id: String,
    doc_id: String,
    title: String,
    group_id: String,
    summary: String,
    allow_ai_read: Bool,
  )
  GroupPreviewDiffCard(
    card_id: String,
    preview: PreviewDiff,
    commands_count: Int,
    critical_count: Int,
    summary: String,
  )
  S16ImpactSliceCard(
    card_id: String,
    doc_id: String,
    affected_nodes: List(String),
    summary: String,
  )
}

pub fn card_id(card: ActionCard) -> String {
  case card {
    S01DraftCard(card_id: id, ..) -> id
    GroupPreviewDiffCard(card_id: id, ..) -> id
    S16ImpactSliceCard(card_id: id, ..) -> id
  }
}

/// Fail-closed JSON-декодер карточек ActionCard.
/// Запрещённые типы ("sign_document", "raw_html" и любые неизвестные) отклоняются.
pub fn decode_action_card() -> decode.Decoder(ActionCard) {
  use kind <- decode.field("kind", decode.string)
  case kind {
    "s01_draft" -> {
      use id <- decode.field("card_id", decode.string)
      use doc_id <- decode.field("doc_id", decode.string)
      use title <- decode.field("title", decode.string)
      use group_id <- decode.optional_field("group_id", "grp-alpha", decode.string)
      use summary <- decode.optional_field("summary", "", decode.string)
      use allow_ai <- decode.optional_field("allow_ai_read", True, decode.bool)
      decode.success(S01DraftCard(
        card_id: id,
        doc_id: doc_id,
        title: title,
        group_id: group_id,
        summary: summary,
        allow_ai_read: allow_ai,
      ))
    }
    "group_preview_diff" -> {
      use id <- decode.field("card_id", decode.string)
      use token <- decode.field("preview_diff_token", decode.string)
      use sha <- decode.field("preview_diff_sha256", decode.string)
      use total <- decode.field("commands_count", decode.int)
      use critical <- decode.field("critical_count", decode.int)
      use reason <- decode.optional_field(
        "reason",
        "Требуется подтверждение руководителя группы",
        decode.string,
      )
      use summary <- decode.optional_field("summary", "", decode.string)
      let diff =
        PreviewDiff(
          preview_diff_token: token,
          preview_diff_sha256: sha,
          reason: reason,
        )
      decode.success(GroupPreviewDiffCard(
        card_id: id,
        preview: diff,
        commands_count: total,
        critical_count: critical,
        summary: summary,
      ))
    }
    "s16_impact_slice" -> {
      use id <- decode.field("card_id", decode.string)
      use doc_id <- decode.field("doc_id", decode.string)
      use nodes <- decode.field("affected_nodes", decode.list(decode.string))
      use summary <- decode.optional_field("summary", "", decode.string)
      decode.success(S16ImpactSliceCard(
        card_id: id,
        doc_id: doc_id,
        affected_nodes: nodes,
        summary: summary,
      ))
    }
    _ ->
      decode.failure(
        S16ImpactSliceCard(
          card_id: "",
          doc_id: "",
          affected_nodes: [],
          summary: "",
        ),
        "Unsupported or forbidden ActionCard kind",
      )
  }
}

pub fn view_card(
  card: ActionCard,
  on_open_s01_draft on_open_s01_draft: fn(String, String, String, Bool) -> msg,
  on_open_groups on_open_groups: msg,
  on_open_s16 on_open_s16: fn(String) -> msg,
  on_dismiss on_dismiss: fn(String) -> msg,
) -> Element(msg) {
  case card {
    S01DraftCard(
      card_id: id,
      doc_id: doc_id,
      title: title,
      group_id: _group_id,
      summary: summary,
      allow_ai_read: allow_ai,
    ) ->
      html.article(
        [
          attribute.class("fd-card"),
          attribute.attribute("data-action-card", "s01_draft"),
        ],
        [
          html.div([attribute.class("fd-card-head")], [
            html.strong([], [html.text("Черновик документа S-01")]),
            html.span([attribute.class("fd-badge fd-badge-warn")], [
              html.text("Подписывает только человек · 63-ФЗ"),
            ]),
          ]),
          html.p([], [html.text(title)]),
          html.p([], [html.text(summary)]),
          html.div([attribute.class("fd-hg-actions")], [
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn"),
                event.on_click(on_open_s01_draft(doc_id, title, summary, allow_ai)),
              ],
              [html.text("Открыть в редакторе S-01")],
            ),
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn fd-btn-quiet"),
                event.on_click(on_dismiss(id)),
              ],
              [html.text("Скрыть")],
            ),
          ]),
        ],
      )

    GroupPreviewDiffCard(
      card_id: id,
      preview: _diff,
      commands_count: commands_count,
      critical_count: critical_count,
      summary: summary,
    ) ->
      html.article(
        [
          attribute.class("fd-card"),
          attribute.attribute("data-action-card", "group_preview_diff"),
        ],
        [
          html.div([attribute.class("fd-card-head")], [
            html.strong([], [html.text("Предпросмотр изменений группы")]),
            html.span([attribute.class("fd-badge fd-badge-warn")], [
              html.text("Требуется подтверждение человека"),
            ]),
          ]),
          html.p([], [html.text(summary)]),
          html.p([], [
            html.text(
              "Действий в плане: "
              <> int.to_string(commands_count)
              <> " · критических: "
              <> int.to_string(critical_count),
            ),
          ]),
          html.div([attribute.class("fd-hg-actions")], [
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn"),
                event.on_click(on_open_groups),
              ],
              [html.text("Перейти к подтверждению")],
            ),
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn fd-btn-quiet"),
                event.on_click(on_dismiss(id)),
              ],
              [html.text("Скрыть")],
            ),
          ]),
        ],
      )

    S16ImpactSliceCard(
      card_id: id,
      doc_id: doc_id,
      affected_nodes: nodes,
      summary: summary,
    ) ->
      html.article(
        [
          attribute.class("fd-card"),
          attribute.attribute("data-action-card", "s16_impact_slice"),
        ],
        [
          html.div([attribute.class("fd-card-head")], [
            html.strong([], [
              html.text("Что затронет этот документ (срез схемы S-16)"),
            ]),
            html.span([attribute.class("fd-badge")], [html.text(doc_id)]),
          ]),
          html.p([], [html.text(summary)]),
          keyed.ul(
            [],
            list.index_map(nodes, fn(node, idx) {
              #(
                id <> "-node-" <> int.to_string(idx),
                html.li([], [html.text(node)]),
              )
            }),
          ),
          html.div([attribute.class("fd-hg-actions")], [
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn"),
                event.on_click(on_open_s16(doc_id)),
              ],
              [html.text("Открыть схему процесса")],
            ),
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn fd-btn-quiet"),
                event.on_click(on_dismiss(id)),
              ],
              [html.text("Скрыть")],
            ),
          ]),
        ],
      )
  }
}
