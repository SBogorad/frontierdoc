//// УКЛАД (FrontierDoc) — Сфокусированный экран проверки и подписи человеком (human_signoff_url)
//// и компактный блок выдачи/отзыва токена внешнего ИИ-агента (Волна 2.3 + v3).
//// Опирается напрямую на контракты Лапласа frontierdoc_shared_contracts/external_agent:
//// - fail-closed TOCTOU-проверка 64-hex diff_sha256 и revision_sha256;
//// - риск-выжимка против усталости от подтверждений (даты, суммы, роли, пункты, источники);
//// - строгий бейдж 63-ФЗ / МЧД 003 без кнопки «не спрашивать повторно»;
//// - выдача и мягкий отзыв Bearer-токенов внешнего агента с membership_epoch и 152-ФЗ strict_tokenized.

import frontierdoc_shared_contracts/external_agent.{
  type ExternalAgentRejection, type ExternalAgentScope,
  type ExternalAgentToken, type HumanSignoffHandoff, AnalyzeS16Impact, DraftS01,
  ExternalAgentToken, HumanSignoffHandoff, PreviewGroupDiff, ReadAcl,
  StrictTokenized152Fz, is_token_active, scope_wire, validate_external_token,
  verify_signoff_toctou,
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

pub type ClauseChange {
  ClauseModified(clause_ref: String, summary_ru: String)
  ClauseRemoved(clause_ref: String, summary_ru: String)
  ClauseAdded(clause_ref: String, summary_ru: String)
}

pub type DataSourceCitation {
  DataSourceCitation(
    source_id: String,
    title_ru: String,
    excerpt_ru: String,
  )
}

/// Структурированная риск-выжимка против «усталости от подтверждений» (anti-approval-fatigue).
pub type SignoffRiskSummary {
  SignoffRiskSummary(
    document_title_ru: String,
    key_dates: List(String),
    monetary_amounts: List(String),
    affected_roles: List(String),
    clause_changes: List(ClauseChange),
    data_sources: List(DataSourceCitation),
  )
}

pub type SignoffDecision {
  PendingHumanReview
  ConfirmedByHuman(handoff_id: String)
  RejectedByHuman(handoff_id: String)
}

pub type Model {
  Model(
    handoff: HumanSignoffHandoff,
    actual_diff_sha256: String,
    actual_revision_sha256: String,
    risk_summary: SignoffRiskSummary,
    decision: SignoffDecision,
    current_user_id: String,
    group_id: String,
    current_membership_epoch: Int,
    tokens: List(ExternalAgentToken),
    selected_scopes: List(ExternalAgentScope),
    next_token_seq: Int,
    notice_ru: Option(String),
  )
}

pub type Msg {
  ConfirmHumanSignoff
  RejectHumanSignoff
  ToggleScope(ExternalAgentScope)
  IssueExternalToken
  RevokeExternalToken(token_id: String)
  BumpMembershipEpoch
}

pub fn initial_model(
  handoff: HumanSignoffHandoff,
  actual_diff_sha256: String,
  actual_revision_sha256: String,
  risk_summary: SignoffRiskSummary,
  current_user_id: String,
  group_id: String,
  current_membership_epoch: Int,
) -> Model {
  Model(
    handoff: handoff,
    actual_diff_sha256: actual_diff_sha256,
    actual_revision_sha256: actual_revision_sha256,
    risk_summary: risk_summary,
    decision: PendingHumanReview,
    current_user_id: current_user_id,
    group_id: group_id,
    current_membership_epoch: current_membership_epoch,
    tokens: [],
    selected_scopes: [ReadAcl, DraftS01],
    next_token_seq: 1,
    notice_ru: None,
  )
}

/// Готовая модель для встраивания в редактор S-01 (согласована с контрактом external_agent).
pub fn default_s01_model(
  doc_id: String,
  doc_title: String,
  user_id: String,
  group_id: String,
) -> Model {
  let diff_hex =
    "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  let rev_hex =
    "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"
  let handoff =
    HumanSignoffHandoff(
      handoff_id: "ho-s01-001",
      human_signoff_url: "/app/signoff/ho-s01-001",
      preview_diff_token: "preview-s01-001",
      target_id: doc_id,
      diff_sha256: diff_hex,
      revision_sha256: rev_hex,
      one_time_use: True,
      expires_in_seconds: 900,
    )
  let summary =
    SignoffRiskSummary(
      document_title_ru: doc_title,
      key_dates: ["Срок согласования: 3 рабочих дня"],
      monetary_amounts: ["Без финансовых обязательств"],
      affected_roles: ["Руководитель группы", "Юрист"],
      clause_changes: [
        ClauseModified("п. 2.1", "Уточнён порядок хранения черновика в группе."),
      ],
      data_sources: [
        DataSourceCitation(
          source_id: "src-reg-1",
          title_ru: "Регламент документооборота УКЛАД",
          excerpt_ru: "Официальное подписание выполняется только человеком по 63-ФЗ.",
        ),
      ],
    )
  initial_model(handoff, diff_hex, rev_hex, summary, user_id, group_id, 1)
}

pub fn init(initial: Model) -> #(Model, Effect(Msg)) {
  #(initial, effect.none())
}

pub fn toctou_check(
  model: Model,
) -> Result(HumanSignoffHandoff, ExternalAgentRejection) {
  verify_signoff_toctou(
    model.handoff,
    model.actual_diff_sha256,
    model.actual_revision_sha256,
  )
}

pub fn scope_label_ru(scope: ExternalAgentScope) -> String {
  case scope {
    ReadAcl -> "Чтение прав и документов"
    DraftS01 -> "Создание черновиков"
    PreviewGroupDiff -> "Предпросмотр прав группы"
    AnalyzeS16Impact -> "Анализ влияния на схему"
  }
}

pub fn rejection_message_ru(reason: ExternalAgentRejection) -> String {
  case reason {
    external_agent.ToctouDiffMismatch ->
      "Подписание заблокировано: предложенные изменения были обновлены после передачи ссылки. Запросите новую проверку."
    external_agent.ToctouRevisionMismatch ->
      "Подписание заблокировано: исходный документ изменился с момента подготовки предложения. Обновите проверку."
    external_agent.InvalidSha256Digest ->
      "Подписание заблокировано: отсутствует корректная контрольная сумма проверки."
    external_agent.SignoffMustBeOneTime ->
      "Подписание заблокировано: ссылка подтверждения должна быть одноразовой."
    external_agent.SignoffTtlOutOfBounds ->
      "Подписание заблокировано: срок действия ссылки подтверждения вышел за допустимые границы."
    external_agent.InvalidSignoffUrl ->
      "Подписание заблокировано: некорректный адрес страницы подтверждения."
    external_agent.UnsafeMarkupInField ->
      "Обнаружена недопустимая разметка в данных передачи."
    external_agent.IndirectPromptInjectionDetected ->
      "Обнаружена попытка подмены инструкций в тексте документа."
    external_agent.TokenRevoked -> "Токен внешнего агента уже отозван."
    external_agent.MembershipEpochMismatch ->
      "Токен недействителен: состав или права группы изменились."
    external_agent.EmptyScopeList ->
      "Выберите хотя бы одно разрешённое действие для токена."
    external_agent.MissingDelegator ->
      "Не указан владелец, выдающий делегированный токен."
  }
}

fn toggle_scope_in_list(
  scopes: List(ExternalAgentScope),
  target: ExternalAgentScope,
) -> List(ExternalAgentScope) {
  case list.contains(scopes, target) {
    True -> list.filter(scopes, fn(s) { s != target })
    False -> list.append(scopes, [target])
  }
}

pub fn update(model: Model, msg: Msg) -> #(Model, Effect(Msg)) {
  case msg {
    ConfirmHumanSignoff ->
      case toctou_check(model) {
        Ok(valid) -> #(
          Model(
            ..model,
            decision: ConfirmedByHuman(valid.handoff_id),
            notice_ru: Some(
              "Проверка пройдена. Переход к подписанию человеком по 63-ФЗ / МЧД 003.",
            ),
          ),
          effect.none(),
        )
        Error(reason) -> #(
          Model(..model, notice_ru: Some(rejection_message_ru(reason))),
          effect.none(),
        )
      }

    RejectHumanSignoff -> #(
      Model(
        ..model,
        decision: RejectedByHuman(model.handoff.handoff_id),
        notice_ru: Some("Предложение внешнего агента отклонено человеком."),
      ),
      effect.none(),
    )

    ToggleScope(scope) -> #(
      Model(
        ..model,
        selected_scopes: toggle_scope_in_list(model.selected_scopes, scope),
        notice_ru: None,
      ),
      effect.none(),
    )

    IssueExternalToken -> {
      let candidate =
        ExternalAgentToken(
          token_id: "ext-tok-" <> int.to_string(model.next_token_seq),
          delegated_by_user_id: model.current_user_id,
          group_id: model.group_id,
          membership_epoch: model.current_membership_epoch,
          scopes: model.selected_scopes,
          dlp_mode: StrictTokenized152Fz,
          revoked: False,
        )
      case validate_external_token(candidate, model.current_membership_epoch) {
        Ok(valid_token) -> #(
          Model(
            ..model,
            tokens: [valid_token, ..model.tokens],
            next_token_seq: model.next_token_seq + 1,
            notice_ru: Some(
              "Выдан ограниченный токен внешнего агента (152-ФЗ: строгая токенизация ПДн).",
            ),
          ),
          effect.none(),
        )
        Error(reason) -> #(
          Model(..model, notice_ru: Some(rejection_message_ru(reason))),
          effect.none(),
        )
      }
    }

    RevokeExternalToken(target_id) -> {
      let next_tokens =
        list.map(model.tokens, fn(tok) {
          case tok.token_id == target_id {
            True -> ExternalAgentToken(..tok, revoked: True)
            False -> tok
          }
        })
      #(
        Model(
          ..model,
          tokens: next_tokens,
          notice_ru: Some("Токен внешнего агента отозван."),
        ),
        effect.none(),
      )
    }

    BumpMembershipEpoch -> #(
      Model(
        ..model,
        current_membership_epoch: model.current_membership_epoch + 1,
        notice_ru: Some(
          "Права группы обновлены: ранее выданные токены предыдущей эпохи автоматически заблокированы.",
        ),
      ),
      effect.none(),
    )
  }
}

fn view_clause_change(change: ClauseChange, idx: Int) -> #(String, Element(Msg)) {
  let key = "clause-" <> int.to_string(idx)
  case change {
    ClauseModified(clause_ref, summary_ru) -> #(
      key,
      html.li([attribute.attribute("data-clause-change", "modified")], [
        html.strong([], [html.text("Изменён " <> clause_ref <> ": ")]),
        html.text(summary_ru),
      ]),
    )
    ClauseRemoved(clause_ref, summary_ru) -> #(
      key,
      html.li([attribute.attribute("data-clause-change", "removed")], [
        html.strong([], [html.text("Исключён " <> clause_ref <> ": ")]),
        html.text(summary_ru),
      ]),
    )
    ClauseAdded(clause_ref, summary_ru) -> #(
      key,
      html.li([attribute.attribute("data-clause-change", "added")], [
        html.strong([], [html.text("Добавлен " <> clause_ref <> ": ")]),
        html.text(summary_ru),
      ]),
    )
  }
}

fn view_risk_summary(summary: SignoffRiskSummary) -> Element(Msg) {
  html.section(
    [
      attribute.class("fd-card fd-risk-summary"),
      attribute.attribute("data-risk-summary", "1"),
    ],
    [
      html.h3([attribute.class("fd-card-title")], [
        html.text("Ключевые риски перед подписью"),
      ]),
      html.p([], [html.strong([], [html.text(summary.document_title_ru)])]),
      html.div([attribute.class("fd-hg-grid")], [
        html.div([attribute.class("fd-hg-kv"), attribute.attribute("data-risk-block", "dates")], [
          html.strong([attribute.class("fd-hg-k")], [html.text("Даты и сроки")]),
          html.ul(
            [attribute.class("fd-list-clean")],
            list.map(summary.key_dates, fn(item) {
              html.li([], [html.text(item)])
            }),
          ),
        ]),
        html.div([attribute.class("fd-hg-kv"), attribute.attribute("data-risk-block", "amounts")], [
          html.strong([attribute.class("fd-hg-k")], [html.text("Суммы и обязательства")]),
          html.ul(
            [attribute.class("fd-list-clean")],
            list.map(summary.monetary_amounts, fn(item) {
              html.li([], [html.text(item)])
            }),
          ),
        ]),
        html.div([attribute.class("fd-hg-kv"), attribute.attribute("data-risk-block", "roles")], [
          html.strong([attribute.class("fd-hg-k")], [html.text("Затронутые роли")]),
          html.ul(
            [attribute.class("fd-list-clean")],
            list.map(summary.affected_roles, fn(item) {
              html.li([], [html.text(item)])
            }),
          ),
        ]),
      ]),
      html.div([attribute.attribute("data-risk-block", "clauses")], [
        html.strong([attribute.class("fd-label")], [
          html.text("Изменённые и исключённые пункты"),
        ]),
        keyed.ul(
          [attribute.class("fd-list-clean")],
          list.index_map(summary.clause_changes, view_clause_change),
        ),
      ]),
      html.div([attribute.attribute("data-risk-block", "sources")], [
        html.strong([attribute.class("fd-label")], [
          html.text("Откуда агент взял эти данные"),
        ]),
        keyed.ul(
          [attribute.class("fd-list-clean")],
          list.map(summary.data_sources, fn(src) {
            #(
              src.source_id,
              html.li([], [
                html.strong([], [html.text(src.title_ru <> ": ")]),
                html.text(src.excerpt_ru),
              ]),
            )
          }),
        ),
      ]),
    ],
  )
}

fn view_token_item(
  token: ExternalAgentToken,
  current_epoch: Int,
) -> #(String, Element(Msg)) {
  let active = is_token_active(token, current_epoch)
  let status_text = case token.revoked {
    True -> "Отозван"
    False ->
      case active {
        True -> "Активен"
        False -> "Неактивен (эпоха устарела)"
      }
  }
  let scopes_text =
    token.scopes
    |> list.map(scope_label_ru)
    |> string.join(", ")

  #(
    token.token_id,
    html.li(
      [
        attribute.class("fd-msg-item"),
        attribute.attribute("data-token-id", token.token_id),
        attribute.attribute(
          "data-token-active",
          case active {
            True -> "1"
            False -> "0"
          },
        ),
      ],
      [
        html.div([attribute.class("fd-card-head")], [
          html.strong([], [html.text(token.token_id)]),
          html.span([attribute.class("fd-badge")], [html.text(status_text)]),
        ]),
        html.p([], [html.text("Разрешения: " <> scopes_text)]),
        html.p([], [
          html.text(
            "Эпоха доступа: "
            <> int.to_string(token.membership_epoch)
            <> " · 152-ФЗ: строгая токенизация ПДн",
          ),
        ]),
        case token.revoked {
          True -> element.none()
          False ->
            html.button(
              [
                attribute.type_("button"),
                attribute.class("fd-btn fd-btn-quiet"),
                attribute.attribute("data-revoke-token", token.token_id),
                event.on_click(RevokeExternalToken(token.token_id)),
              ],
              [html.text("Отозвать токен")],
            )
        },
      ],
    ),
  )
}

fn view_external_agent_tokens(
  model: Model,
  mark_primary: Bool,
) -> Element(Msg) {
  let all_scopes = [ReadAcl, DraftS01, PreviewGroupDiff, AnalyzeS16Impact]
  let issue_attrs = case mark_primary {
    True -> [
      attribute.type_("button"),
      attribute.class("fd-btn fd-btn-primary"),
      attribute.attribute("data-primary-action", "1"),
      attribute.attribute("data-issue-token", "1"),
      event.on_click(IssueExternalToken),
    ]
    False -> [
      attribute.type_("button"),
      attribute.class("fd-btn"),
      attribute.attribute("data-issue-token", "1"),
      event.on_click(IssueExternalToken),
    ]
  }
  html.section(
    [
      attribute.class("fd-card fd-agent-tokens"),
      attribute.attribute("data-external-agent-tokens", "1"),
    ],
    [
      html.div([attribute.class("fd-card-head")], [
        html.h3([attribute.class("fd-card-title")], [
          html.text("Доступ внешнего ИИ-агента"),
        ]),
        html.span([attribute.class("fd-badge")], [
          html.text(
            "Эпоха доступа: " <> int.to_string(model.current_membership_epoch),
          ),
        ]),
      ]),
      html.p([], [
        html.text(
          "Агент действует только в пределах выбранных прав. Режим 152-ФЗ: строгая токенизация ПДн. Право подписи и удаления физически недоступно.",
        ),
      ]),
      html.div(
        [attribute.class("fd-pill-group")],
        list.map(all_scopes, fn(scope) {
          let selected = list.contains(model.selected_scopes, scope)
          html.button(
            [
              attribute.type_("button"),
              attribute.class(case selected {
                True -> "fd-btn"
                False -> "fd-btn fd-btn-quiet"
              }),
              attribute.attribute(
                "aria-pressed",
                case selected {
                  True -> "true"
                  False -> "false"
                },
              ),
              attribute.attribute("data-scope-toggle", scope_wire(scope)),
              event.on_click(ToggleScope(scope)),
            ],
            [html.text(scope_label_ru(scope))],
          )
        }),
      ),
      html.div([attribute.class("fd-hg-actions")], [
        html.button(issue_attrs, [html.text("Выдать токен внешнему агенту")]),
      ]),
      case list.is_empty(model.tokens) {
        True ->
          html.p([attribute.class("fd-notice")], [
            html.text("Активных токенов внешних агентов пока нет."),
          ])
        False ->
          keyed.ul(
            [attribute.class("fd-msg-list fd-list-clean")],
            list.map(model.tokens, fn(tok) {
              view_token_item(tok, model.current_membership_epoch)
            }),
          )
      },
    ],
  )
}

fn render_signoff_section(model: Model, mark_primary: Bool) -> Element(Msg) {
  let toctou = toctou_check(model)
  let toctou_ok = case toctou {
    Ok(_) -> True
    Error(_) -> False
  }
  let decision_text = case model.decision {
    PendingHumanReview -> "Ожидает решения человека"
    ConfirmedByHuman(_) -> "Подтверждено человеком"
    RejectedByHuman(_) -> "Отклонено человеком"
  }
  let confirm_attrs = case mark_primary {
    True -> [
      attribute.type_("button"),
      attribute.class("fd-btn fd-btn-primary"),
      attribute.attribute("data-primary-action", "1"),
      attribute.attribute("data-confirm-signoff", "1"),
      attribute.disabled(!toctou_ok),
      event.on_click(ConfirmHumanSignoff),
    ]
    False -> [
      attribute.type_("button"),
      attribute.class("fd-btn"),
      attribute.attribute("data-confirm-signoff", "1"),
      attribute.disabled(!toctou_ok),
      event.on_click(ConfirmHumanSignoff),
    ]
  }

  html.section(
    [
      attribute.class("fd-card fd-human-signoff"),
      attribute.attribute("data-wave2-3-module", "human_signoff_view"),
      attribute.attribute(
        "data-toctou-status",
        case toctou_ok {
          True -> "verified"
          False -> "blocked"
        },
      ),
    ],
    [
      html.div([attribute.class("fd-card-head")], [
        html.h2([attribute.class("fd-card-title")], [
          html.text("Проверка и подпись человеком"),
        ]),
        html.span(
          [
            attribute.class("fd-badge fd-badge-warn"),
            attribute.attribute("data-legal-badge-63fz", "1"),
          ],
          [html.text("Подписывает только человек · 63-ФЗ / МЧД 003")],
        ),
      ]),
      html.p([attribute.attribute("data-signoff-decision", "1")], [
        html.text("Статус проверки: " <> decision_text),
      ]),
      case toctou {
        Ok(_) ->
          html.p(
            [
              attribute.class("fd-notice fd-notice-ok"),
              attribute.attribute("data-toctou-banner", "ok"),
            ],
            [
              html.text(
                "Целостность версии и изменений подтверждена: документ не менялся с момента подготовки предложения.",
              ),
            ],
          )
        Error(reason) ->
          html.div(
            [
              attribute.class("fd-notice fd-notice-warn"),
              attribute.attribute("data-toctou-banner", "blocked"),
              attribute.attribute("role", "alert"),
            ],
            [html.p([], [html.text(rejection_message_ru(reason))])],
          )
      },
      view_risk_summary(model.risk_summary),
      html.div([attribute.class("fd-hg-actions")], [
        html.button(confirm_attrs, [
          html.text("Подтвердить и перейти к подписи"),
        ]),
        html.button(
          [
            attribute.type_("button"),
            attribute.class("fd-btn fd-btn-quiet"),
            attribute.attribute("data-reject-signoff", "1"),
            event.on_click(RejectHumanSignoff),
          ],
          [html.text("Отклонить предложение")],
        ),
      ]),
      case model.notice_ru {
        None -> element.none()
        Some(note) ->
          html.p(
            [
              attribute.class("fd-notice"),
              attribute.attribute("data-signoff-notice", "1"),
            ],
            [html.text(note)],
          )
      },
      view_external_agent_tokens(model, mark_primary),
    ],
  )
}

pub fn view(model: Model) -> Element(Msg) {
  render_signoff_section(model, True)
}

/// Встроенный вид для вкладки S-01 (без расхода квоты data-primary-action="1").
pub fn view_embedded(model: Model) -> Element(Msg) {
  render_signoff_section(model, False)
}
