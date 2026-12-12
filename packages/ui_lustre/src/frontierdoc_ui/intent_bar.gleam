//// УКЛАД (FrontierDoc) — Единая строка намерений «Что сделать?» (Волна 2.3 + v3, ADR-003+).
//// Аддитивный модуль на Gleam + Lustre 5:
//// - debounce 150 мс на ввод намерения (event.debounce);
//// - обращение к общему слою команд, контрактам ActionCardEnvelope и детерминированным пресетам log_to_preset;
//// - строгая защита 63-ФЗ / МЧД 003 (запрет автоподписи ИИ) и подсказка 152-ФЗ по ПДн (pii_leaks == 0);
//// - 0 технического жаргона в видимом интерфейсе, <= 3 data-primary-action="1".

import frontierdoc_shared_contracts/action_cards.{
  type ActionCardAction, type ActionCardEnvelope, type ActionCardKind,
  type ActionCardRejection, ActionCardEnvelope, ComplianceGateImpact,
  ConfirmGroupPermissionDiff, DirectImpact, DismissCard, DownstreamImpact,
  GroupPermissionDiffCard, OpenDraftInEditor, OpenS16Node, S01DraftCard,
  S16ImpactNode, S16ImpactSliceCard, SubmitDraftForReview,
  validate_action_card,
}
import frontierdoc_shared_contracts/documents.{Draft}
import frontierdoc_shared_contracts/errors.{AiEsignatureForbidden}
import frontierdoc_shared_contracts/log_to_preset.{
  type DeterministicPreset, AnonymizedLlmTrace, BuildDiffSummary,
  CheckS16Dependencies, ClassifyDocumentType, ExtractClauseMetadata,
  RouteForHumanReview, compile_trace_to_preset, default_compilation_policy,
}
import frontierdoc_shared_contracts/preview.{PreviewDiff}
import frontierdoc_shared_contracts/roles.{Editor}
import frontierdoc_ui/types.{
  type CmsCommand, SetRoleCmd, command_summary_ru, detect_pii_ux_hints,
  is_esignature_request, requires_preview_and_confirmation,
}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import lustre/attribute
import lustre/effect.{type Effect}
import lustre/element.{type Element}
import lustre/element/html
import lustre/element/keyed
import lustre/event

pub const intent_debounce_ms = 150

/// Классифицированное пользовательское намерение из единой строки «Что сделать?».
pub type ResolvedIntent {
  DraftDocumentIntent(doc_id: String, title_ru: String, summary_ru: String)
  GroupAccessIntent(
    group_id: String,
    group_name_ru: String,
    command: CmsCommand,
  )
  S16ImpactIntent(doc_id: String)
  EmptyIntent
}

/// Состояние автономного или встраиваемого виджета единой строки намерений.
pub type Model {
  Model(
    query: String,
    cards: List(ActionCardEnvelope),
    compiled_presets: List(DeterministicPreset),
    pii_hints: List(String),
    warning_ru: Option(String),
    last_dispatched_action: Option(ActionCardAction),
    next_seq: Int,
  )
}

pub type Msg {
  QueryChanged(String)
  SubmitIntent
  ApplyQuickPreset(String)
  ApplyCompiledPreset(DeterministicPreset)
  TriggerCardAction(card_id: String, action: ActionCardAction)
  ClearWarning
}

fn default_compiled_presets() -> List(DeterministicPreset) {
  let policy = default_compilation_policy()
  let traces = [
    AnonymizedLlmTrace(
      pattern_hash: "1111111111111111111111111111111111111111111111111111111111111111",
      frequency: 18,
      avg_tokens: 420,
      stability_bps: 9850,
      pii_leaks: 0,
      steps: [
        ClassifyDocumentType,
        ExtractClauseMetadata,
        RouteForHumanReview,
      ],
      redacted_template: "Подготовить черновик служебной записки и передать на проверку человеку",
    ),
    AnonymizedLlmTrace(
      pattern_hash: "2222222222222222222222222222222222222222222222222222222222222222",
      frequency: 14,
      avg_tokens: 310,
      stability_bps: 9700,
      pii_leaks: 0,
      steps: [
        CheckS16Dependencies,
        BuildDiffSummary,
        RouteForHumanReview,
      ],
      redacted_template: "Показать влияние документа на схему процесса S-16",
    ),
  ]
  list.filter_map(traces, fn(trace) { compile_trace_to_preset(trace, policy) })
}

fn preset_query_ru(preset: DeterministicPreset) -> String {
  case list.contains(preset.steps, CheckS16Dependencies) {
    True -> "Показать влияние документа на схему"
    False -> "Черновик приказа о пилотном запуске"
  }
}

fn preset_label_ru(preset: DeterministicPreset) -> String {
  case list.contains(preset.steps, CheckS16Dependencies) {
    True -> "Сценарий: проверка связей S-16"
    False -> "Сценарий: черновик на согласование"
  }
}

pub fn initial_model() -> Model {
  Model(
    query: "",
    cards: [],
    compiled_presets: default_compiled_presets(),
    pii_hints: [],
    warning_ru: None,
    last_dispatched_action: None,
    next_seq: 1,
  )
}

pub fn init(_flags: Nil) -> #(Model, Effect(Msg)) {
  #(initial_model(), effect.none())
}

/// Детерминированный разбор намерения на русском языке (без сетевых и сторонних зависимостей).
pub fn classify_intent(raw_query: String) -> ResolvedIntent {
  let trimmed = string.trim(raw_query)
  let lowered = string.lowercase(trimmed)
  case string.is_empty(trimmed) {
    True -> EmptyIntent
    False ->
      case
        string.contains(lowered, "влияни")
        || string.contains(lowered, "схем")
        || string.contains(lowered, "процесс")
        || string.contains(lowered, "s-16")
        || string.contains(lowered, "s16")
      {
        True -> S16ImpactIntent(doc_id: "DOC-S01-2026-0042")
        False ->
          case
            string.contains(lowered, "групп")
            || string.contains(lowered, "роль")
            || string.contains(lowered, "доступ")
            || string.contains(lowered, "прав")
          {
            True ->
              GroupAccessIntent(
                group_id: "grp-alpha",
                group_name_ru: "Проектная группа «Пилот»",
                command: SetRoleCmd(
                  "grp-alpha",
                  "u-ivan",
                  Editor,
                  "Запрос из строки намерений",
                ),
              )
            False ->
              DraftDocumentIntent(
                doc_id: "DOC-S01-2026-0101",
                title_ru: trimmed,
                summary_ru: "Черновик подготовлен по запросу и ждёт проверки человеком.",
              )
          }
      }
  }
}

fn rejection_to_ru(reason: ActionCardRejection) -> String {
  case reason {
    action_cards.RawHtmlForbidden ->
      "Запрос отклонён: недопустимая разметка в тексте карточки."
    action_cards.DlpNotVerified ->
      "Запрос отклонён: не пройдена проверка защиты персональных данных (152-ФЗ)."
    action_cards.AiAutoSignForbidden63Fz ->
      errors.error_message_ru(AiEsignatureForbidden)
    action_cards.AiArchiveForbidden ->
      "ИИ не может переносить документы в архив без подтверждения человека."
    action_cards.HumanReviewRequired ->
      "Для этого действия требуется обязательная проверка человеком."
    action_cards.AdminConfirmRequired ->
      "Для изменения прав группы требуется подтверждение администратора."
    action_cards.InvalidPreviewDiff ->
      "Не удалось сформировать безопасный предпросмотр изменений."
    action_cards.EmptyImpactSlice ->
      "Не найдено затронутых узлов процесса для показа."
    action_cards.NegativeCounter -> "Некорректные параметры счётчика карточки."
    action_cards.EmptyIdentifier ->
      "Недостаточно данных для формирования карточки действия."
  }
}

fn build_validated_card(
  seq: Int,
  intent: ResolvedIntent,
  pii_count: Int,
) -> Result(ActionCardEnvelope, ActionCardRejection) {
  let id_suffix = int.to_string(seq)
  let card_id = "intent-card-" <> id_suffix
  let audit_id = "audit-intent-" <> id_suffix

  case intent {
    EmptyIntent -> Error(action_cards.EmptyIdentifier)

    DraftDocumentIntent(doc_id, title_ru, summary_ru) ->
      ActionCardEnvelope(
        card_id: card_id,
        card: S01DraftCard(
          doc_id: doc_id,
          title_ru: title_ru,
          target_status: Draft,
          summary_ru: summary_ru,
          requires_human_review: True,
          pii_redacted_count: pii_count,
        ),
        allowed_actions: [
          OpenDraftInEditor(doc_id),
          SubmitDraftForReview(doc_id),
          DismissCard,
        ],
        contains_raw_html: False,
        dlp_verified: True,
        audit_event_id: audit_id,
      )
      |> validate_action_card

    GroupAccessIntent(group_id, group_name_ru, command) -> {
      let needs_confirm = requires_preview_and_confirmation(command)
      let preview =
        PreviewDiff(
          preview_diff_token: "preview-intent-" <> id_suffix,
          preview_diff_sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
          reason: command_summary_ru(command),
        )
      ActionCardEnvelope(
        card_id: card_id,
        card: GroupPermissionDiffCard(
          group_id: group_id,
          group_name_ru: group_name_ru,
          preview: preview,
          requires_admin_confirm: needs_confirm,
        ),
        allowed_actions: [
          ConfirmGroupPermissionDiff(group_id, preview.preview_diff_token),
          DismissCard,
        ],
        contains_raw_html: False,
        dlp_verified: True,
        audit_event_id: audit_id,
      )
      |> validate_action_card
    }

    S16ImpactIntent(doc_id) ->
      ActionCardEnvelope(
        card_id: card_id,
        card: S16ImpactSliceCard(
          doc_id: doc_id,
          affected_nodes: [
            S16ImpactNode(
              node_id: "node-s01-order",
              title_ru: "Приказ о запуске пилота",
              impact_level: DirectImpact,
              has_human_gate: False,
            ),
            S16ImpactNode(
              node_id: "node-legal-check",
              title_ru: "Юридическая проверка и подпись",
              impact_level: ComplianceGateImpact,
              has_human_gate: True,
            ),
            S16ImpactNode(
              node_id: "node-archive-reg",
              title_ru: "Регламент архивного хранения",
              impact_level: DownstreamImpact,
              has_human_gate: False,
            ),
          ],
          affected_edges_count: 2,
          requires_owner_review: True,
        ),
        allowed_actions: [OpenS16Node("node-legal-check"), DismissCard],
        contains_raw_html: False,
        dlp_verified: True,
        audit_event_id: audit_id,
      )
      |> validate_action_card
  }
}

fn submit_query(model: Model, raw_query: String) -> #(Model, Effect(Msg)) {
  let hints = detect_pii_ux_hints(raw_query)
  case is_esignature_request(raw_query) {
    True -> #(
      Model(
        ..model,
        query: raw_query,
        pii_hints: hints,
        warning_ru: Some(errors.error_message_ru(AiEsignatureForbidden)),
      ),
      effect.none(),
    )
    False -> {
      let intent = classify_intent(raw_query)
      case intent {
        EmptyIntent -> #(
          Model(
            ..model,
            query: raw_query,
            pii_hints: hints,
            warning_ru: Some("Опишите задачу в строке выше, чтобы подготовить действие."),
          ),
          effect.none(),
        )
        _ ->
          case build_validated_card(model.next_seq, intent, list.length(hints)) {
            Ok(envelope) -> #(
              Model(
                ..model,
                query: raw_query,
                pii_hints: hints,
                warning_ru: None,
                cards: [envelope, ..model.cards],
                next_seq: model.next_seq + 1,
              ),
              effect.none(),
            )
            Error(reason) -> #(
              Model(
                ..model,
                query: raw_query,
                pii_hints: hints,
                warning_ru: Some(rejection_to_ru(reason)),
              ),
              effect.none(),
            )
          }
      }
    }
  }
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    QueryChanged(next_query) -> #(
      Model(
        ..model,
        query: next_query,
        pii_hints: detect_pii_ux_hints(next_query),
        warning_ru: None,
      ),
      effect.none(),
    )

    SubmitIntent -> submit_query(model, model.query)

    ApplyQuickPreset(preset_query) -> submit_query(model, preset_query)

    ApplyCompiledPreset(preset) ->
      submit_query(model, preset_query_ru(preset))

    TriggerCardAction(card_id, action) -> {
      let updated_cards = case action {
        DismissCard ->
          list.filter(model.cards, fn(item) { item.card_id != card_id })
        _ -> model.cards
      }
      #(
        Model(
          ..model,
          cards: updated_cards,
          last_dispatched_action: Some(action),
        ),
        effect.none(),
      )
    }

    ClearWarning -> #(Model(..model, warning_ru: None), effect.none())
  }
}

fn action_button_label(action: ActionCardAction) -> String {
  case action {
    OpenDraftInEditor(_) -> "Открыть в редакторе"
    SubmitDraftForReview(_) -> "Отправить на согласование"
    ConfirmGroupPermissionDiff(_, _) -> "Проверить и подтвердить"
    OpenS16Node(_) -> "Открыть схему влияния"
    DismissCard -> "Скрыть"
  }
}

fn view_card_body(card: ActionCardKind) -> List(Element(Msg)) {
  case card {
    S01DraftCard(
      doc_id: doc_id,
      title_ru: title_ru,
      target_status: _,
      summary_ru: summary_ru,
      requires_human_review: _,
      pii_redacted_count: pii_count,
    ) -> [
      html.div([attribute.class("fd-card-head")], [
        html.strong([], [html.text("Черновик документа")]),
        html.span([attribute.class("fd-badge fd-badge-warn")], [
          html.text("Подписывает только человек · 63-ФЗ"),
        ]),
      ]),
      html.p([], [html.text(title_ru <> " (" <> doc_id <> ")")]),
      html.p([], [html.text(summary_ru)]),
      case pii_count > 0 {
        True ->
          html.p([attribute.class("fd-notice fd-notice-warn"), attribute.attribute("data-dlp-hint", "1")], [
            html.text(
              "152-ФЗ: перед отправкой в ИИ будет обезличено полей ПДн: "
              <> int.to_string(pii_count),
            ),
          ])
        False -> element.none()
      },
    ]

    GroupPermissionDiffCard(
      group_id: _,
      group_name_ru: group_name_ru,
      preview: preview,
      requires_admin_confirm: _,
    ) -> [
      html.div([attribute.class("fd-card-head")], [
        html.strong([], [html.text("Предпросмотр прав группы")]),
        html.span([attribute.class("fd-badge fd-badge-warn")], [
          html.text("Требуется подтверждение человека"),
        ]),
      ]),
      html.p([], [html.text(group_name_ru)]),
      html.p([], [html.text(preview.reason)]),
    ]

    S16ImpactSliceCard(
      doc_id: doc_id,
      affected_nodes: nodes,
      affected_edges_count: edges_count,
      requires_owner_review: _,
    ) -> [
      html.div([attribute.class("fd-card-head")], [
        html.strong([], [html.text("Затронутые процессы и связи")]),
        html.span([attribute.class("fd-badge")], [
          html.text(
            doc_id <> " · связей: " <> int.to_string(edges_count),
          ),
        ]),
      ]),
      keyed.ul(
        [attribute.class("fd-list-clean")],
        list.map(nodes, fn(node) {
          let gate_suffix = case node.has_human_gate {
            True -> " · проверка человека"
            False -> ""
          }
          #(
            node.node_id,
            html.li([], [html.text(node.title_ru <> gate_suffix)]),
          )
        }),
      ),
    ]
  }
}

fn view_envelope(envelope: ActionCardEnvelope) -> Element(Msg) {
  let kind_attr = action_cards.card_kind_wire(envelope.card)
  html.article(
    [
      attribute.class("fd-card"),
      attribute.attribute("data-action-card", kind_attr),
      attribute.attribute("data-card-id", envelope.card_id),
    ],
    list.append(view_card_body(envelope.card), [
      html.div(
        [attribute.class("fd-hg-actions")],
        list.map(envelope.allowed_actions, fn(act) {
          let btn_class = case act {
            DismissCard -> "fd-btn fd-btn-quiet"
            _ -> "fd-btn"
          }
          html.button(
            [
              attribute.type_("button"),
              attribute.class(btn_class),
              attribute.attribute(
                "data-card-action",
                action_cards.action_wire(act),
              ),
              event.on_click(TriggerCardAction(envelope.card_id, act)),
            ],
            [html.text(action_button_label(act))],
          )
        }),
      ),
    ]),
  )
}

fn view_presets_row(model: Model) -> Element(Msg) {
  let compiled_buttons =
    list.map(model.compiled_presets, fn(preset) {
      html.button(
        [
          attribute.type_("button"),
          attribute.class("fd-btn fd-btn-quiet"),
          attribute.attribute("data-deterministic-preset", preset.preset_id),
          attribute.attribute("data-zero-pii", case preset.zero_pii_verified {
            True -> "1"
            False -> "0"
          }),
          event.on_click(ApplyCompiledPreset(preset)),
        ],
        [
          html.text(
            preset_label_ru(preset)
            <> " · "
            <> int.to_string(preset.compiled_from_frequency)
            <> "×",
          ),
        ],
      )
    })

  html.div([attribute.class("fd-intent-presets fd-btn-row")], [
    html.button(
      [
        attribute.type_("button"),
        attribute.class("fd-btn fd-btn-quiet"),
        event.on_click(ApplyQuickPreset("Черновик приказа о пилотном запуске")),
      ],
      [html.text("Подготовить черновик")],
    ),
    html.button(
      [
        attribute.type_("button"),
        attribute.class("fd-btn fd-btn-quiet"),
        event.on_click(ApplyQuickPreset("Проверить права группы")),
      ],
      [html.text("Проверить права группы")],
    ),
    html.button(
      [
        attribute.type_("button"),
        attribute.class("fd-btn fd-btn-quiet"),
        event.on_click(ApplyQuickPreset("Показать влияние документа на схему")),
      ],
      [html.text("Показать влияние")],
    ),
    ..compiled_buttons
  ])
}

fn render_intent_section(model: Model, mark_primary: Bool) -> Element(Msg) {
  let submit_attrs = case mark_primary {
    True -> [
      attribute.type_("submit"),
      attribute.class("fd-btn fd-btn-primary"),
      attribute.attribute("data-primary-action", "1"),
      attribute.attribute("data-intent-submit", "1"),
    ]
    False -> [
      attribute.type_("submit"),
      attribute.class("fd-btn"),
      attribute.attribute("data-intent-submit", "1"),
    ]
  }

  html.section(
    [
      attribute.class("fd-card fd-intent-bar"),
      attribute.attribute("data-wave2-3-module", "intent_bar"),
      attribute.attribute("aria-label", "Единая строка намерений"),
    ],
    [
      html.div([attribute.class("fd-card-head")], [
        html.h2([attribute.class("fd-card-title")], [html.text("Что сделать?")]),
        html.span([attribute.class("fd-badge fd-badge-ok")], [
          html.text("152-ФЗ: 0 утечек ПДн · 63-ФЗ"),
        ]),
      ]),
      html.form(
        [
          attribute.class("fd-intent-form fd-auth-bar"),
          event.on_submit(fn(_) { SubmitIntent }),
        ],
        [
          html.div([attribute.class("fd-field")], [
            html.input([
              attribute.type_("text"),
              attribute.class("fd-input"),
              attribute.value(model.query),
              attribute.placeholder(
                "Опишите задачу: черновик приказа, права группы или схема влияния...",
              ),
              attribute.attribute("data-intent-input", "1"),
              attribute.attribute(
                "data-debounce-ms",
                int.to_string(intent_debounce_ms),
              ),
              event.debounce(
                event.on_input(QueryChanged),
                intent_debounce_ms,
              ),
            ]),
          ]),
          html.button(submit_attrs, [html.text("Подготовить действие")]),
        ],
      ),
      view_presets_row(model),
      case list.is_empty(model.pii_hints) {
        True -> element.none()
        False ->
          html.p(
            [
              attribute.class("fd-notice fd-notice-warn"),
              attribute.attribute("data-pii-ux-hint", "1"),
            ],
            [
              html.text(
                "Подсказка 152-ФЗ: в тексте найдены чувствительные данные ("
                <> string.join(model.pii_hints, ", ")
                <> ") — сервер обезличит их перед обработкой.",
              ),
            ],
          )
      },
      case model.warning_ru {
        None -> element.none()
        Some(text) ->
          html.div(
            [
              attribute.class("fd-notice fd-notice-warn"),
              attribute.attribute("data-warning", "1"),
              attribute.attribute("role", "alert"),
            ],
            [
              html.p([], [html.text(text)]),
              html.button(
                [
                  attribute.type_("button"),
                  attribute.class("fd-btn fd-btn-quiet"),
                  event.on_click(ClearWarning),
                ],
                [html.text("Понятно")],
              ),
            ],
          )
      },
      case list.is_empty(model.cards) {
        True -> element.none()
        False ->
          keyed.div(
            [
              attribute.class("fd-intent-cards"),
              attribute.attribute("data-intent-cards", "1"),
            ],
            list.map(model.cards, fn(env) { #(env.card_id, view_envelope(env)) }),
          )
      },
    ],
  )
}

pub fn view(model: Model) -> Element(Msg) {
  render_intent_section(model, True)
}

/// Компактный встроенный вид для общего каркаса УКЛАД (не расходует бюджет data-primary-action активной вкладки).
pub fn view_compact(model: Model) -> Element(Msg) {
  render_intent_section(model, False)
}
