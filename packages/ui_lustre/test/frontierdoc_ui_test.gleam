import frontierdoc_shared_contracts/audit.{
  DlpGateStatus, DocumentArchived, MerkleAuditReceipt,
}
import frontierdoc_shared_contracts/documents
import frontierdoc_shared_contracts/envelope
import frontierdoc_shared_contracts/errors
import frontierdoc_shared_contracts/groups.{ProjectGroup, TrainingGroup}
import frontierdoc_shared_contracts/preview.{AssistantReplyMeta, PreviewDiff}
import frontierdoc_shared_contracts/roles.{
  Editor, GroupAdmin, Member, Owner, Student, Viewer,
}
import frontierdoc_ui.{
  AddActionCard, AskPersonalAssistant, AssistantReplied, RecordAuditReceipt, RecordDlpStatus,
  RequestManualPreview, S01Archived, S01Restored, SelectTab, ToggleAssistant,
  UpdateAssistantPrompt, UpdateS01Body,
}
import frontierdoc_ui/api.{AssistantReply, AuthProfile, ContractError}
import frontierdoc_ui/types.{
  AddMemberCmd, ArchiveGroupCmd, BearerAgent, CookieCsrf, CreateGroupCmd, Guest,
  RemoveMemberCmd, SetRoleCmd, TabAuth, TabGroups, TabMessages, TabS01, TabS16,
  detect_pii_ux_hints, is_esignature_request, requires_preview_and_confirmation,
}
import gleam/http.{Post}
import gleam/http/request
import gleam/json
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import gleeunit
import gleeunit/should
import frontierdoc_ui/s16_impact_canvas
import frontierdoc_ui/action_cards.{
  GroupPreviewDiffCard, S01DraftCard, S16ImpactSliceCard,
}
import lustre
import lustre/dev/query
import lustre/dev/simulate
import lustre/element

pub fn main() {
  gleeunit.main()
}

fn count_occurrences(haystack: String, needle: String) -> Int {
  list.length(string.split(haystack, needle)) - 1
}

pub fn rbac_role_ranks_and_delegation_from_shared_contracts_test() {
  roles.role_rank(Viewer) |> should.equal(1)
  roles.role_rank(Student) |> should.equal(2)
  roles.role_rank(Member) |> should.equal(2)
  roles.role_rank(Editor) |> should.equal(3)
  roles.role_rank(GroupAdmin) |> should.equal(4)
  roles.role_rank(Owner) |> should.equal(5)
  roles.can_delegate(GroupAdmin, Editor) |> should.be_true
  roles.can_delegate(GroupAdmin, Owner) |> should.be_false
}

pub fn critical_commands_use_shared_contracts_test() {
  requires_preview_and_confirmation(CreateGroupCmd("G", ProjectGroup))
  |> should.be_false
  requires_preview_and_confirmation(AddMemberCmd("g1", "u1", Member))
  |> should.be_false
  requires_preview_and_confirmation(RemoveMemberCmd("g1", "u1", "ok"))
  |> should.be_true
  requires_preview_and_confirmation(SetRoleCmd("g1", "u1", Editor, "promo"))
  |> should.be_true
  requires_preview_and_confirmation(ArchiveGroupCmd("g1", "done"))
  |> should.be_true
}

pub fn auth_channel_strict_xor_headers_test() {
  let cookie_req =
    api.build_request(Post, "/api/cms/commands", CookieCsrf("csrf-123"), "{}")
  request.get_header(cookie_req, "x-csrf-token")
  |> should.equal(Ok("csrf-123"))
  request.get_header(cookie_req, "authorization")
  |> should.be_error

  let bearer_req =
    api.build_request(Post, "/api/cms/commands", BearerAgent("tok-999"), "{}")
  request.get_header(bearer_req, "authorization")
  |> should.equal(Ok("Bearer tok-999"))
  request.get_header(bearer_req, "x-csrf-token")
  |> should.be_error
}

pub fn envelope_and_flat_json_decode_test() {
  let wrapped =
    "{\"ok\":true,\"data\":{\"display_name\":\"Анна\",\"role\":\"group_admin\",\"csrf_token\":\"tok-1\"}}"
  json.parse(wrapped, api.decode_auth_profile())
  |> should.equal(Ok(AuthProfile("Анна", GroupAdmin, "tok-1")))

  let flat =
    "{\"display_name\":\"Иван\",\"role\":\"owner\",\"csrf_token\":\"tok-2\"}"
  json.parse(flat, api.decode_auth_profile())
  |> should.equal(Ok(AuthProfile("Иван", Owner, "tok-2")))
}

pub fn api_error_codes_render_russian_messages_test() {
  let all = [
    errors.PreviewTokenRequired,
    errors.PhysicalDeleteForbidden,
    errors.AiEsignatureForbidden,
    errors.PiiUntokenizedForbidden,
    errors.DocumentNotFound,
    errors.MembershipRevokedOrStale,
    errors.DelegationEscalationForbidden,
    errors.SignedDocumentImmutable,
    errors.PromotionVetoBlocked,
  ]
  list.each(all, fn(code) {
    let msg = api.api_error_message_ru(ContractError(code))
    string.is_empty(msg) |> should.be_false
    let encoded = envelope.encode_error_envelope(code)
    api.decode_contract_error(encoded) |> should.equal(Some(code))
  })
}

pub fn s01_archive_and_restore_use_shared_routes_test() {
  documents.archive_route_path("DOC-S01-2026-0042")
  |> should.equal("/api/s01/documents/DOC-S01-2026-0042/archive")
  documents.restore_route_path("DOC-S01-2026-0042")
  |> should.equal("/api/s01/documents/DOC-S01-2026-0042/restore")
}

pub fn ux_pii_and_esignature_guard_test() {
  let hints =
    detect_pii_ux_hints("Почта ivan@uklad.local, телефон +7 999 000-00-00")
  list.length(hints) |> should.equal(2)
  is_esignature_request("Подпиши документ за меня") |> should.be_true
  is_esignature_request("Сделай краткое резюме документа") |> should.be_false
}

// ─── Встроенные DOM/HTML-тесты Lustre 5 (lustre/dev/query + element.to_string) ──

pub fn view_auth_screen_lustre_query_and_adr003_test() {
  let model = frontierdoc_ui.initial_model(Guest, "")
  let rendered = frontierdoc_ui.view(model)
  let html = element.to_string(rendered)

  let h2_sel = query.tag("h2") |> query.and(query.text("Вход и доступ"))
  let audit_sel =
    query.tag("summary") |> query.and(query.text("Для проверяющего"))
  let login_btn = query.tag("button") |> query.and(query.text("Войти"))

  query.has(in: rendered, matching: h2_sel) |> should.be_true
  query.has(in: rendered, matching: audit_sel) |> should.be_true
  query.has(in: rendered, matching: login_btn) |> should.be_true
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true
  string.contains(html, "data-auditor-details=\"1\"") |> should.be_true
}

pub fn view_groups_screen_and_delegation_guard_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(groups_model, _) = frontierdoc_ui.update(base, SelectTab(TabGroups))
  let rendered = frontierdoc_ui.view(groups_model)
  let html = element.to_string(rendered)

  let h2_sel = query.tag("h2") |> query.and(query.text("Группы и ИИ-админ"))
  let plan_btn =
    query.tag("button")
    |> query.and(query.text("Сформировать план действий"))

  query.has(in: rendered, matching: h2_sel) |> should.be_true
  query.has(in: rendered, matching: plan_btn) |> should.be_true
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true

  let #(escalated, _) =
    frontierdoc_ui.update(
      groups_model,
      RequestManualPreview(SetRoleCmd("grp-alpha", "u-ivan", Owner, "test")),
    )
  let esc_view = frontierdoc_ui.view(escalated)
  let err_sel =
    query.tag("p")
    |> query.and(query.text(errors.error_message_ru(
      errors.DelegationEscalationForbidden,
    )))
  query.has(in: esc_view, matching: err_sel) |> should.be_true
}

pub fn view_s01_screen_archive_restore_and_pii_alert_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(s01_model, _) = frontierdoc_ui.update(base, SelectTab(TabS01))
  let rendered = frontierdoc_ui.view(s01_model)
  let html = element.to_string(rendered)

  let h2_sel =
    query.tag("h2") |> query.and(query.text("Редактор документа S-01"))
  let archive_btn =
    query.tag("button") |> query.and(query.text("Перенести в архив"))
  let audit_sel =
    query.tag("summary") |> query.and(query.text("Для проверяющего"))

  query.has(in: rendered, matching: h2_sel) |> should.be_true
  query.has(in: rendered, matching: archive_btn) |> should.be_true
  query.has(in: rendered, matching: audit_sel) |> should.be_true
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true
  string.contains(html, ">Удалить<") |> should.be_false

  let #(pii_model, _) =
    frontierdoc_ui.update(
      s01_model,
      UpdateS01Body("Контакт ivan@uklad.local, +7 999 000-00-00"),
    )
  let pii_html = element.to_string(frontierdoc_ui.view(pii_model))
  string.contains(pii_html, "Подсказка 152-ФЗ") |> should.be_true

  let #(archived_model, _) =
    frontierdoc_ui.update(s01_model, S01Archived(Ok("Архивировано")))
  let archived_view = frontierdoc_ui.view(archived_model)
  let restore_btn =
    query.tag("button") |> query.and(query.text("Восстановить из архива"))
  let archived_badge =
    query.tag("strong") |> query.and(query.text("В архиве"))
  query.has(in: archived_view, matching: restore_btn) |> should.be_true
  query.has(in: archived_view, matching: archived_badge) |> should.be_true

  let #(restored_model, _) =
    frontierdoc_ui.update(archived_model, S01Restored(Ok("Восстановлено")))
  let restored_view = frontierdoc_ui.view(restored_model)
  let draft_badge = query.tag("strong") |> query.and(query.text("Черновик"))
  query.has(in: restored_view, matching: draft_badge) |> should.be_true
}

pub fn view_personal_assistant_63fz_guard_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, ToggleAssistant)
  let #(m2, _) =
    frontierdoc_ui.update(m1, UpdateAssistantPrompt("Подпиши документ за меня"))
  let #(m3, _) = frontierdoc_ui.update(m2, AskPersonalAssistant)

  let rendered = frontierdoc_ui.view(m3)
  let html = element.to_string(rendered)
  let ask_btn = query.tag("button") |> query.and(query.text("Спросить"))

  query.has(in: rendered, matching: ask_btn) |> should.be_true
  string.contains(html, errors.error_message_ru(errors.AiEsignatureForbidden))
  |> should.be_true
  string.contains(html, "data-warning=\"1\"") |> should.be_true
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true
}

pub fn all_tabs_enforce_adr003_and_adr010_invariants_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let tabs = [TabAuth, TabGroups, TabS01, TabMessages, TabS16]
  list.each(tabs, fn(tab) {
    let #(m, _) = frontierdoc_ui.update(base, SelectTab(tab))
    let html = element.to_string(frontierdoc_ui.view(m))
    let lower = string.lowercase(html)
    { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
    |> should.be_true
    string.contains(lower, "18" <> "85") |> should.be_false
    string.contains(lower, "psz" <> "ri") |> should.be_false
    string.contains(html, "inner" <> "HTML") |> should.be_false
  })
}

// ─── Новые тесты Волны 2.2 (groups + preview + audit DLP/Merkle) ─────────────

pub fn shared_groups_preview_and_audit_contracts_test() {
  groups.to_wire_group_kind(ProjectGroup) |> should.equal("project")
  groups.to_wire_group_kind(TrainingGroup) |> should.equal("training")

  let valid_diff = PreviewDiff("tok-1", "sha-256", "ok")
  preview.is_valid_preview_diff(valid_diff) |> should.be_true
  preview.is_valid_preview_diff(PreviewDiff("", "sha-256", "bad"))
  |> should.be_false

  let safe_dlp = DlpGateStatus(True, 2, 0, True)
  let unsafe_dlp = DlpGateStatus(True, 1, 1, True)
  audit.is_safe_for_llm(safe_dlp) |> should.be_true
  audit.is_safe_for_llm(unsafe_dlp) |> should.be_false
}

pub fn view_assistant_redacted_count_and_dlp_badge_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, ToggleAssistant)
  let reply =
    AssistantReply(
      answer: "Краткое резюме готово.",
      meta: AssistantReplyMeta(pii_tokenized: True, redacted_count: 3),
      receipt: None,
    )
  let #(m2, _) = frontierdoc_ui.update(m1, AssistantReplied(Ok(reply)))
  let html = element.to_string(frontierdoc_ui.view(m2))

  string.contains(html, "152-ФЗ: защита ПДн активна, обезличено: 3")
  |> should.be_true
}

pub fn view_auditor_merkle_receipt_and_dlp_in_details_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(s01, _) = frontierdoc_ui.update(base, SelectTab(TabS01))
  let hex64 =
    "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  let receipt =
    MerkleAuditReceipt(
      log_size: 42,
      leaf_index: 41,
      leaf_hash_hex: hex64,
      root_hash_hex: hex64,
      event_kind: DocumentArchived,
    )
  let dlp = DlpGateStatus(True, 4, 0, True)

  let #(m1, _) = frontierdoc_ui.update(s01, RecordAuditReceipt(receipt))
  let #(m2, _) = frontierdoc_ui.update(m1, RecordDlpStatus(dlp))

  let rendered = frontierdoc_ui.view(m2)
  let html = element.to_string(rendered)
  let audit_sel =
    query.tag("summary") |> query.and(query.text("Для проверяющего"))

  query.has(in: rendered, matching: audit_sel) |> should.be_true
  string.contains(html, "Квитанция журнала подтверждена: #41 из 42")
  |> should.be_true
  string.contains(html, "Документ перенесён в архив") |> should.be_true
  string.contains(html, "Серверный DLP 152-ФЗ: безопасно для ИИ (обезличено: 4")
  |> should.be_true
  { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
  |> should.be_true
}

pub fn profile_badge_never_duplicates_or_contradicts_guest_test() {
  frontierdoc_ui.format_profile_badge("Гость", Owner)
  |> should.equal("Гость")
  frontierdoc_ui.format_profile_badge("Гость", Viewer)
  |> should.equal("Гость")
  frontierdoc_ui.format_profile_badge("Участник", Member)
  |> should.equal("Участник")
  frontierdoc_ui.format_profile_badge("Анна Петрова", GroupAdmin)
  |> should.equal("Анна Петрова · Администратор группы")
}

pub fn visible_ui_has_no_tech_jargon_and_single_tablist_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let tabs = [TabAuth, TabGroups, TabS01, TabMessages, TabS16]
  list.each(tabs, fn(tab) {
    let #(m, _) = frontierdoc_ui.update(base, SelectTab(tab))
    let html = element.to_string(frontierdoc_ui.view(m))
    string.contains(html, "Gleam + Lustre") |> should.be_false
    string.contains(html, "dev/v0.1.0") |> should.be_false
    string.contains(html, "Human Gate") |> should.be_false
    string.contains(html, "in_approval") |> should.be_false
    string.contains(html, "Гость ·") |> should.be_false
    string.contains(html, "Участник · Участник") |> should.be_false
    count_occurrences(html, "role=\"tablist\"") |> should.equal(1)
    count_occurrences(html, "Личный ИИ-помощник") |> should.equal(1)
  })
}

// ─── Поведенческие тесты Lustre 5 (lustre/dev/simulate) и ActionCard (Эгида §4) ─

pub fn simulate_open_assistant_and_apply_s01_draft_action_card_test() {
  let app =
    lustre.application(
      init: frontierdoc_ui.init,
      update: frontierdoc_ui.update,
      view: frontierdoc_ui.view,
    )
  let card =
    S01DraftCard(
      card_id: "card-s01-1",
      doc_id: "DOC-S01-2026-0099",
      title: "Служебная записка о пилотном запуске",
      group_id: "grp-alpha",
      summary: "Подготовленный черновик для согласования в рабочей группе.",
      allow_ai_read: True,
    )
  let sim =
    simulate.start(app, Nil)
    |> simulate.click(
      on: query.element(query.tag("button") |> query.and(query.text("Личный ИИ-помощник"))),
    )
    |> simulate.message(AddActionCard(card))

  let rendered = simulate.view(sim)
  let html = element.to_string(rendered)
  string.contains(html, "data-action-card=\"s01_draft\"") |> should.be_true
  string.contains(html, "Подписывает только человек · 63-ФЗ") |> should.be_true
  string.contains(html, "inner" <> "HTML") |> should.be_false

  let after_click =
    simulate.click(
      sim,
      on: query.element(query.tag("button") |> query.and(query.text("Открыть в редакторе S-01"))),
    )
  let final_model = simulate.model(after_click)
  final_model.active_tab |> should.equal(TabS01)
  final_model.s01_doc_id |> should.equal("DOC-S01-2026-0099")
  final_model.s01_title |> should.equal("Служебная записка о пилотном запуске")
}

pub fn simulate_s16_impact_slice_and_group_preview_cards_test() {
  let app =
    lustre.application(
      init: frontierdoc_ui.init,
      update: frontierdoc_ui.update,
      view: frontierdoc_ui.view,
    )
  let diff =
    PreviewDiff(
      preview_diff_token: "tok-card-1",
      preview_diff_sha256: "sha-card-1",
      reason: "Проверка прав",
    )
  let sim =
    simulate.start(app, Nil)
    |> simulate.message(AddActionCard(GroupPreviewDiffCard(
      card_id: "card-grp-1",
      preview: diff,
      commands_count: 2,
      critical_count: 1,
      summary: "Изменение роли участника требует подтверждения.",
    )))
    |> simulate.message(AddActionCard(S16ImpactSliceCard(
      card_id: "card-s16-1",
      doc_id: "DOC-S01-2026-0042",
      affected_nodes: ["Узел согласования", "Регламент архивации"],
      summary: "Документ затрагивает 2 узла процесса.",
    )))

  let html = element.to_string(simulate.view(sim))
  string.contains(html, "data-action-card=\"group_preview_diff\"")
  |> should.be_true
  string.contains(html, "data-action-card=\"s16_impact_slice\"")
  |> should.be_true
  string.contains(html, "Требуется подтверждение человека") |> should.be_true

  let on_s16 =
    simulate.click(
      sim,
      on: query.element(query.tag("button") |> query.and(query.text("Открыть схему процесса"))),
    )
  simulate.model(on_s16).active_tab |> should.equal(TabS16)
}

pub fn action_card_decoder_rejects_raw_html_and_auto_sign_test() {
  let ok_json =
    "{\"kind\":\"s01_draft\",\"card_id\":\"c1\",\"doc_id\":\"DOC-1\",\"title\":\"Тест\",\"summary\":\"Описание\"}"
  json.parse(ok_json, action_cards.decode_action_card()) |> should.be_ok

  let forbidden_sign =
    "{\"kind\":\"sign_document\",\"card_id\":\"c2\",\"doc_id\":\"DOC-1\"}"
  json.parse(forbidden_sign, action_cards.decode_action_card())
  |> should.be_error

  let forbidden_html =
    "{\"kind\":\"raw_html\",\"card_id\":\"c3\",\"html\":\"<script>alert(1)</script>\"}"
  json.parse(forbidden_html, action_cards.decode_action_card())
  |> should.be_error
}

// ─── Тесты v3: CSS-паритет 5/5 экранов, 0 заглушек, 0 утечек Bearer, live CRDT + presets ─

pub fn v3_bearer_and_password_never_leak_into_html_value_attribute_test() {
  let secret_bearer = "fd_live_secret_token_9988776655"
  let secret_pass = "SuperSecretPass!2026"
  let m0 = frontierdoc_ui.initial_model(BearerAgent(secret_bearer), secret_bearer)
  let #(m1, _) = frontierdoc_ui.update(m0, frontierdoc_ui.UpdatePassword(secret_pass))
  let #(m2, _) = frontierdoc_ui.update(m1, frontierdoc_ui.UpdateBearer(secret_bearer))
  let html = element.to_string(frontierdoc_ui.view(m2))

  string.contains(html, secret_bearer) |> should.be_false
  string.contains(html, secret_pass) |> should.be_false
  string.contains(html, "data-bearer-input=\"1\"") |> should.be_true
}

pub fn v3_all_five_screens_styled_zero_stubs_and_primary_action_cap_with_assistant_open_test() {
  let forbidden_stubs = [
    "запланирована на этап",
    "запланировано на этап",
    "на следующем шаге",
    "будет реализовано",
    "раздел подключится",
    "coming soon",
    "not implemented yet",
  ]
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(base_open, _) = frontierdoc_ui.update(base, ToggleAssistant)
  let tabs = [TabAuth, TabGroups, TabS01, TabMessages, TabS16]

  list.each(tabs, fn(tab) {
    let #(m, _) = frontierdoc_ui.update(base_open, SelectTab(tab))
    let html = element.to_string(frontierdoc_ui.view(m))
    let lower = string.lowercase(html)

    // Полный CSS-паритет дизайн-системы
    string.contains(html, "fd-card") |> should.be_true
    string.contains(html, "fd-btn") |> should.be_true
    string.contains(html, "fd-tab") |> should.be_true

    // 0 заглушек из контракта Омы ui_screens_v1.json
    list.each(forbidden_stubs, fn(phrase) {
      string.contains(lower, phrase) |> should.be_false
    })

    // Строгий лимит <= 3 primary actions даже при открытом ассистенте
    { count_occurrences(html, "data-primary-action=\"1\"") <= 3 }
    |> should.be_true
    count_occurrences(html, "role=\"tablist\"") |> should.equal(1)
  })
}

pub fn v3_messages_tab_live_compose_and_inbox_render_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, SelectTab(TabMessages))
  let sample_msg =
    types.InboxMessage(
      id: "msg-2026-1",
      sender: "director@uklad.local",
      recipient: "ivan@uklad.local",
      subject: "Согласование пилота",
      body: "Прошу проверить приказ S-01.",
      created_at: "2026-12-11T12:00:00Z",
    )
  let #(m2, _) =
    frontierdoc_ui.update(m1, frontierdoc_ui.InboxLoaded(Ok([sample_msg])))
  let rendered = frontierdoc_ui.view(m2)
  let html = element.to_string(rendered)

  string.contains(html, "data-screen=\"messages\"") |> should.be_true
  string.contains(html, "<form") |> should.be_true
  string.contains(html, "<textarea") |> should.be_true
  string.contains(html, "Отправить") |> should.be_true
  string.contains(html, "Согласование пилота") |> should.be_true
  string.contains(html, "Прошу проверить приказ S-01.") |> should.be_true
}

pub fn v3_s16_tab_renders_real_svg_canvas_with_at_least_20_elements_and_live_crdt_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, SelectTab(TabS16))
  let html = element.to_string(frontierdoc_ui.view(m1))

  string.contains(html, "data-screen=\"s16\"") |> should.be_true
  string.contains(html, "<svg") |> should.be_true
  let svg_elements =
    count_occurrences(html, "<g ")
    + count_occurrences(html, "<rect ")
    + count_occurrences(html, "<circle ")
    + count_occurrences(html, "<line ")
    + count_occurrences(html, "<text ")
  { svg_elements >= 20 } |> should.be_true

  // Проверка +0 WAL при правке и +1 WAL при явном коммите
  let #(m2, _) =
    frontierdoc_ui.update(
      m1,
      frontierdoc_ui.S16CanvasMsg(
        frontierdoc_ui_s16_live_edit_msg(),
      ),
    )
  m2.s16_canvas.live_session.pending_ops_count |> should.equal(1)
  m2.s16_canvas.live_session.wal_entries_count |> should.equal(0)

  let #(m3, _) =
    frontierdoc_ui.update(
      m2,
      frontierdoc_ui.S16CanvasMsg(frontierdoc_ui_s16_live_commit_msg()),
    )
  m3.s16_canvas.live_session.pending_ops_count |> should.equal(0)
  m3.s16_canvas.live_session.wal_entries_count |> should.equal(1)
}

fn frontierdoc_ui_s16_live_edit_msg() {
  s16_impact_canvas.ApplyLiveCanvasEdit("Уточнение связи")
}

fn frontierdoc_ui_s16_live_commit_msg() {
  s16_impact_canvas.CommitLiveCanvasSession
}

pub fn v3_s16_collision_preserves_human_override_and_intent_bar_has_zero_pii_presets_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, SelectTab(TabS16))
  let #(m2, _) =
    frontierdoc_ui.update(
      m1,
      frontierdoc_ui.S16CanvasMsg(
        s16_impact_canvas.SimulateS16AutoImportCollision(
          "title",
          "Ручная правка владельца",
          "Автоимпорт S-16",
        ),
      ),
    )
  let html = element.to_string(frontierdoc_ui.view(m2))
  string.contains(html, "Ручная правка владельца") |> should.be_true
  string.contains(html, "data-deterministic-preset=\"preset_") |> should.be_true
  string.contains(html, "data-zero-pii=\"1\"") |> should.be_true
}

pub fn v3_s01_live_load_and_acl_404_error_test() {
  let base = frontierdoc_ui.initial_model(Guest, "")
  let #(m1, _) = frontierdoc_ui.update(base, SelectTab(TabS01))
  let loaded_doc =
    types.S01LoadedDoc(
      doc_id: "DOC-P1-SECRET",
      doc_type: "приказ",
      group_id: "grp-p1",
      title: "Секретный приказ P1",
      body: "Текст документа P1",
      status: documents.Draft,
      allow_ai_read: False,
    )
  let #(m2, _) = frontierdoc_ui.update(m1, frontierdoc_ui.S01Loaded(Ok(loaded_doc)))
  m2.s01_title |> should.equal("Секретный приказ P1")
  m2.s01_body |> should.equal("Текст документа P1")

  let #(m3, _) =
    frontierdoc_ui.update(
      m1,
      frontierdoc_ui.S01Loaded(Error(api.ContractError(errors.DocumentNotFound))),
    )
  let html = element.to_string(frontierdoc_ui.view(m3))
  string.contains(html, "role=\"alert\"") |> should.be_true
}
