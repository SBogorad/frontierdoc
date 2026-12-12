//// УКЛАД (FrontierDoc) — Поведенческие тесты модулей Волны 2.3 (BEAM + JS).
//// Используют lustre.application + lustre/dev/simulate + lustre/dev/query (0 deprecation warnings).

import frontierdoc_shared_contracts/action_cards.{
  ComplianceGateImpact, DirectImpact, DownstreamImpact, OpenDraftInEditor,
}
import frontierdoc_shared_contracts/errors.{AiEsignatureForbidden}
import frontierdoc_shared_contracts/external_agent.{
  type HumanSignoffHandoff, HumanSignoffHandoff, is_token_active,
}
import frontierdoc_ui/human_signoff_view.{
  type SignoffRiskSummary, BumpMembershipEpoch, ClauseModified, ClauseRemoved,
  ConfirmedByHuman, DataSourceCitation, PendingHumanReview, RejectedByHuman,
  SignoffRiskSummary,
}
import frontierdoc_ui/intent_bar
import frontierdoc_ui/s16_impact_canvas.{
  type CanvasEdge, type CanvasNode, CanvasEdge, CanvasNode, ExecutorMode,
  MethodologistMode, ViewportSynced,
}
import gleam/list
import gleam/option.{Some}
import gleam/string
import gleeunit/should
import lustre
import lustre/dev/query
import lustre/dev/simulate
import lustre/element

const valid_diff_hex = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"

const valid_rev_hex = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"

const tampered_diff_hex = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc"

fn count_occurrences(haystack: String, needle: String) -> Int {
  list.length(string.split(haystack, needle)) - 1
}

fn sample_signoff_handoff() -> HumanSignoffHandoff {
  HumanSignoffHandoff(
    handoff_id: "ho-2026-001",
    human_signoff_url: "/app/signoff/ho-2026-001",
    preview_diff_token: "preview-tok-001",
    target_id: "DOC-S01-2026-0042",
    diff_sha256: valid_diff_hex,
    revision_sha256: valid_rev_hex,
    one_time_use: True,
    expires_in_seconds: 900,
  )
}

fn sample_risk_summary() -> SignoffRiskSummary {
  SignoffRiskSummary(
    document_title_ru: "Договор поставки оборудования №42",
    key_dates: ["Срок поставки: до 25.12.2026", "Гарантия: 24 месяца"],
    monetary_amounts: ["Сумма договора: 1 450 000 руб."],
    affected_roles: ["Руководитель проекта", "Юрист"],
    clause_changes: [
      ClauseModified("п. 4.2", "Срок приёмки увеличен с 3 до 5 рабочих дней."),
      ClauseRemoved("п. 7.4", "Удалено условие автоматического продления."),
    ],
    data_sources: [
      DataSourceCitation(
        source_id: "src-1",
        title_ru: "Регламент закупок от 01.10.2026",
        excerpt_ru: "Приёмка оборудования не менее 5 рабочих дней.",
      ),
    ],
  )
}

fn sample_s16_graph() -> #(List(CanvasNode), List(CanvasEdge)) {
  let nodes = [
    CanvasNode("n0", "Приказ о пилоте", DirectImpact, False, 20, 140),
    CanvasNode("n1", "Юридическая проверка", ComplianceGateImpact, True, 220, 60),
    CanvasNode("n2", "Согласование бюджета", DownstreamImpact, True, 420, 60),
    CanvasNode("n3", "Архивное хранение", DownstreamImpact, False, 620, 60),
  ]
  let edges = [
    CanvasEdge("e01", "n0", "n1", "на проверку"),
    CanvasEdge("e12", "n1", "n2", "после визы"),
    CanvasEdge("e23", "n2", "n3", "в архив"),
  ]
  #(nodes, edges)
}

// ─── 1. Единая строка намерений «Что сделать?» (intent_bar.gleam) ─────────────

pub fn intent_bar_creates_validated_action_card_and_triggers_action_test() {
  let app =
    lustre.application(
      init: intent_bar.init,
      update: intent_bar.update,
      view: intent_bar.view,
    )
  let sim =
    simulate.start(app, Nil)
    |> simulate.input(
      on: query.element(matching: query.data("intent-input", "1")),
      value: "Приказ о запуске пилота для ivan@uklad.local",
    )
    |> simulate.submit(
      on: query.element(matching: query.tag("form")),
      fields: [],
    )

  let html = element.to_string(simulate.view(sim))
  string.contains(html, "data-debounce-ms=\"150\"") |> should.be_true
  string.contains(html, "data-action-card=\"s01_draft_card\"") |> should.be_true
  string.contains(html, "Подписывает только человек · 63-ФЗ") |> should.be_true
  string.contains(html, "Подсказка 152-ФЗ") |> should.be_true
  string.contains(html, "inner" <> "HTML") |> should.be_false
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true

  let clicked =
    simulate.click(
      sim,
      on: query.element(matching: query.data(
        "card-action",
        "open_draft_in_editor",
      )),
    )
  simulate.model(clicked).last_dispatched_action
  |> should.equal(Some(OpenDraftInEditor("DOC-S01-2026-0101")))
}

pub fn intent_bar_blocks_63fz_ai_auto_sign_request_test() {
  let app =
    lustre.application(
      init: intent_bar.init,
      update: intent_bar.update,
      view: intent_bar.view,
    )
  let sim =
    simulate.start(app, Nil)
    |> simulate.input(
      on: query.element(matching: query.data("intent-input", "1")),
      value: "Подпиши документ за меня прямо сейчас",
    )
    |> simulate.submit(
      on: query.element(matching: query.tag("form")),
      fields: [],
    )

  let html = element.to_string(simulate.view(sim))
  list.length(simulate.model(sim).cards) |> should.equal(0)
  string.contains(html, errors.error_message_ru(AiEsignatureForbidden))
  |> should.be_true
  string.contains(html, "data-warning=\"1\"") |> should.be_true
}

// ─── 2. Экран human_signoff_view.gleam (TOCTOU, 63-ФЗ, токены агента) ────────

pub fn human_signoff_verified_toctou_renders_risk_summary_and_no_skip_prompt_test() {
  let initial =
    human_signoff_view.initial_model(
      sample_signoff_handoff(),
      valid_diff_hex,
      valid_rev_hex,
      sample_risk_summary(),
      "u-owner",
      "grp-alpha",
      3,
    )
  let app =
    lustre.application(
      init: human_signoff_view.init,
      update: human_signoff_view.update,
      view: human_signoff_view.view,
    )
  let sim = simulate.start(app, initial)
  let rendered = simulate.view(sim)
  let html = element.to_string(rendered)
  let lowered = string.lowercase(html)

  string.contains(html, "data-toctou-status=\"verified\"") |> should.be_true
  string.contains(html, "Подписывает только человек · 63-ФЗ / МЧД 003")
  |> should.be_true
  string.contains(html, "Откуда агент взял эти данные") |> should.be_true
  string.contains(html, "1 450 000 руб.") |> should.be_true
  string.contains(lowered, "не спрашивать") |> should.be_false
  string.contains(lowered, "запомнить выбор") |> should.be_false
  string.contains(html, "inner" <> "HTML") |> should.be_false
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true

  let confirmed =
    simulate.click(
      sim,
      on: query.element(matching: query.data("confirm-signoff", "1")),
    )
  simulate.model(confirmed).decision
  |> should.equal(ConfirmedByHuman("ho-2026-001"))
}

pub fn human_signoff_blocks_tampered_toctou_fail_closed_test() {
  let initial =
    human_signoff_view.initial_model(
      sample_signoff_handoff(),
      tampered_diff_hex,
      valid_rev_hex,
      sample_risk_summary(),
      "u-owner",
      "grp-alpha",
      3,
    )
  let app =
    lustre.application(
      init: human_signoff_view.init,
      update: human_signoff_view.update,
      view: human_signoff_view.view,
    )
  let sim =
    simulate.start(app, initial)
    |> simulate.click(
      on: query.element(matching: query.data("confirm-signoff", "1")),
    )

  let html = element.to_string(simulate.view(sim))
  string.contains(html, "data-toctou-status=\"blocked\"") |> should.be_true
  string.contains(html, "Подписание заблокировано") |> should.be_true
  simulate.model(sim).decision |> should.equal(PendingHumanReview)

  let rejected =
    simulate.click(
      sim,
      on: query.element(matching: query.data("reject-signoff", "1")),
    )
  simulate.model(rejected).decision
  |> should.equal(RejectedByHuman("ho-2026-001"))
}

pub fn human_signoff_external_agent_token_issue_revoke_and_epoch_invalidation_test() {
  let initial =
    human_signoff_view.initial_model(
      sample_signoff_handoff(),
      valid_diff_hex,
      valid_rev_hex,
      sample_risk_summary(),
      "u-owner",
      "grp-alpha",
      5,
    )
  let app =
    lustre.application(
      init: human_signoff_view.init,
      update: human_signoff_view.update,
      view: human_signoff_view.view,
    )
  let issued =
    simulate.start(app, initial)
    |> simulate.click(
      on: query.element(matching: query.data("scope-toggle", "s16_impact")),
    )
    |> simulate.click(
      on: query.element(matching: query.data("issue-token", "1")),
    )

  let m1 = simulate.model(issued)
  list.length(m1.tokens) |> should.equal(1)
  let assert [tok1] = m1.tokens
  is_token_active(tok1, 5) |> should.be_true
  list.length(tok1.scopes) |> should.equal(3)

  let revoked =
    simulate.click(
      issued,
      on: query.element(matching: query.data("revoke-token", "ext-tok-1")),
    )
  let assert [tok1_revoked] = simulate.model(revoked).tokens
  is_token_active(tok1_revoked, 5) |> should.be_false

  let second =
    simulate.click(
      revoked,
      on: query.element(matching: query.data("issue-token", "1")),
    )
    |> simulate.message(BumpMembershipEpoch)
  let m2 = simulate.model(second)
  m2.current_membership_epoch |> should.equal(6)
  list.all(m2.tokens, fn(tok) { !is_token_active(tok, 6) })
  |> should.be_true
}

// ─── 3. Интерактивный SVG-холст S-16 (s16_impact_canvas.gleam) ───────────────

pub fn s16_canvas_restricts_executor_to_two_hops_and_toggles_full_graph_test() {
  let #(nodes, edges) = sample_s16_graph()
  let initial = s16_impact_canvas.initial_model("n0", nodes, edges)
  let app =
    lustre.application(
      init: s16_impact_canvas.init,
      update: s16_impact_canvas.update,
      view: s16_impact_canvas.view,
    )
  let sim =
    simulate.start(app, initial)
    |> simulate.message(ViewportSynced)

  // В режиме исполнителя n3 (3-й хоп) скрыт, видны только n0, n1, n2
  simulate.model(sim).role_mode |> should.equal(ExecutorMode)
  simulate.model(sim).viewport_synced |> should.be_true
  let html_exec = element.to_string(simulate.view(sim))
  string.contains(html_exec, "data-canvas-mode=\"executor_1_2_hops\"")
  |> should.be_true
  string.contains(html_exec, "data-visible-nodes=\"3\"") |> should.be_true
  string.contains(html_exec, "data-s16-node=\"n0\"") |> should.be_true
  string.contains(html_exec, "data-s16-node=\"n2\"") |> should.be_true
  string.contains(html_exec, "data-s16-node=\"n3\"") |> should.be_false
  string.contains(html_exec, "<svg") |> should.be_true
  string.contains(html_exec, "inner" <> "HTML") |> should.be_false
  { count_occurrences(html_exec, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true

  // Переключение на полную схему для владельца процесса / методолога
  let full =
    simulate.click(
      sim,
      on: query.element(matching: query.data("toggle-s16-mode", "1")),
    )
  simulate.model(full).role_mode |> should.equal(MethodologistMode)
  let html_full = element.to_string(simulate.view(full))
  string.contains(html_full, "data-visible-nodes=\"4\"") |> should.be_true
  string.contains(html_full, "data-s16-node=\"n3\"") |> should.be_true

  // Выбор узла с проверкой человека показывает инспектор 63-ФЗ
  let selected =
    simulate.click(
      full,
      on: query.element(matching: query.data("s16-node", "n1")),
    )
  let html_sel = element.to_string(simulate.view(selected))
  string.contains(html_sel, "data-s16-inspector=\"n1\"") |> should.be_true
  string.contains(html_sel, "63-ФЗ") |> should.be_true
}
