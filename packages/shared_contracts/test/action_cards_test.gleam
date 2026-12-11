import frontierdoc_shared_contracts/action_cards.{
  ActionCardEnvelope, AdminConfirmRequired, AiArchiveForbidden,
  AiAutoSignForbidden63Fz, ComplianceGateImpact, ConfirmGroupPermissionDiff,
  DirectImpact, DismissCard, DlpNotVerified, EmptyImpactSlice,
  GroupPermissionDiffCard, HumanReviewRequired, InvalidPreviewDiff,
  OpenDraftInEditor, OpenS16Node, RawHtmlForbidden, S01DraftCard, S16ImpactNode,
  S16ImpactSliceCard, SubmitDraftForReview, action_wire, card_kind_wire,
  card_title_ru, encode_action_card_summary_json, impact_level_wire,
  validate_action_card,
}
import frontierdoc_shared_contracts/documents.{Archived, Draft, InReview, Signed}
import frontierdoc_shared_contracts/preview.{PreviewDiff}
import gleam/string
import gleeunit/should

pub fn s01_draft_card_valid_passes_test() {
  let card =
    ActionCardEnvelope(
      card_id: "card-s01-01",
      card: S01DraftCard(
        doc_id: "doc-101",
        title_ru: "Служебная записка по обучению",
        target_status: Draft,
        summary_ru: "Подготовлен черновик документа для проверки человеком",
        requires_human_review: True,
        pii_redacted_count: 2,
      ),
      allowed_actions: [
        OpenDraftInEditor("doc-101"),
        SubmitDraftForReview("doc-101"),
        DismissCard,
      ],
      contains_raw_html: False,
      dlp_verified: True,
      audit_event_id: "evt-001",
    )

  validate_action_card(card) |> should.equal(Ok(card))
  card_kind_wire(card.card) |> should.equal("s01_draft_card")
  let encoded = encode_action_card_summary_json(card)
  string.contains(encoded, "s01_draft_card") |> should.be_true
}

pub fn s01_draft_card_rejects_signed_and_archived_63fz_test() {
  let base_signed =
    ActionCardEnvelope(
      card_id: "card-s01-bad-sign",
      card: S01DraftCard(
        doc_id: "doc-102",
        title_ru: "Договор поставки",
        target_status: Signed,
        summary_ru: "Попытка автоподписи",
        requires_human_review: True,
        pii_redacted_count: 0,
      ),
      allowed_actions: [DismissCard],
      contains_raw_html: False,
      dlp_verified: True,
      audit_event_id: "evt-002",
    )
  validate_action_card(base_signed) |> should.equal(Error(AiAutoSignForbidden63Fz))

  let base_archived =
    ActionCardEnvelope(
      ..base_signed,
      card: S01DraftCard(
        doc_id: "doc-102",
        title_ru: "Договор поставки",
        target_status: Archived,
        summary_ru: "Попытка архивации через карточку черновика",
        requires_human_review: True,
        pii_redacted_count: 0,
      ),
    )
  validate_action_card(base_archived) |> should.equal(Error(AiArchiveForbidden))

  let no_human_review =
    ActionCardEnvelope(
      ..base_signed,
      card: S01DraftCard(
        doc_id: "doc-102",
        title_ru: "Договор поставки",
        target_status: InReview,
        summary_ru: "Без проверки человеком",
        requires_human_review: False,
        pii_redacted_count: 0,
      ),
    )
  validate_action_card(no_human_review) |> should.equal(Error(HumanReviewRequired))
}

pub fn action_card_rejects_raw_html_flag_and_script_payload_test() {
  let flagged_html =
    ActionCardEnvelope(
      card_id: "card-xss-1",
      card: S01DraftCard(
        doc_id: "doc-103",
        title_ru: "Безопасный заголовок",
        target_status: Draft,
        summary_ru: "Описание",
        requires_human_review: True,
        pii_redacted_count: 0,
      ),
      allowed_actions: [DismissCard],
      contains_raw_html: True,
      dlp_verified: True,
      audit_event_id: "evt-003",
    )
  validate_action_card(flagged_html) |> should.equal(Error(RawHtmlForbidden))

  let injected_script =
    ActionCardEnvelope(
      ..flagged_html,
      contains_raw_html: False,
      card: S01DraftCard(
        doc_id: "doc-103",
        title_ru: "Обычный <script>alert(1)</script>",
        target_status: Draft,
        summary_ru: "Описание",
        requires_human_review: True,
        pii_redacted_count: 0,
      ),
    )
  validate_action_card(injected_script) |> should.equal(Error(RawHtmlForbidden))
}

pub fn action_card_rejects_unverified_dlp_152fz_test() {
  let no_dlp =
    ActionCardEnvelope(
      card_id: "card-dlp-1",
      card: S01DraftCard(
        doc_id: "doc-104",
        title_ru: "Заявление сотрудника",
        target_status: Draft,
        summary_ru: "Черновик без проверки DLP",
        requires_human_review: True,
        pii_redacted_count: 0,
      ),
      allowed_actions: [DismissCard],
      contains_raw_html: False,
      dlp_verified: False,
      audit_event_id: "evt-004",
    )
  validate_action_card(no_dlp) |> should.equal(Error(DlpNotVerified))
}

pub fn group_permission_diff_card_requires_valid_preview_and_confirm_test() {
  let good_preview =
    PreviewDiff(
      preview_diff_token: "tok-grp-01",
      preview_diff_sha256: "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
      reason: "Назначить участника редактором учебной группы",
    )
  let ok_card =
    ActionCardEnvelope(
      card_id: "card-grp-01",
      card: GroupPermissionDiffCard(
        group_id: "grp-1",
        group_name_ru: "Пилотная учебная группа",
        preview: good_preview,
        requires_admin_confirm: True,
      ),
      allowed_actions: [
        ConfirmGroupPermissionDiff("grp-1", "tok-grp-01"),
        DismissCard,
      ],
      contains_raw_html: False,
      dlp_verified: True,
      audit_event_id: "evt-005",
    )
  validate_action_card(ok_card) |> should.equal(Ok(ok_card))

  let no_confirm =
    ActionCardEnvelope(
      ..ok_card,
      card: GroupPermissionDiffCard(
        group_id: "grp-1",
        group_name_ru: "Пилотная учебная группа",
        preview: good_preview,
        requires_admin_confirm: False,
      ),
    )
  validate_action_card(no_confirm) |> should.equal(Error(AdminConfirmRequired))

  let bad_preview =
    ActionCardEnvelope(
      ..ok_card,
      card: GroupPermissionDiffCard(
        group_id: "grp-1",
        group_name_ru: "Пилотная учебная группа",
        preview: PreviewDiff(
          preview_diff_token: "",
          preview_diff_sha256: "",
          reason: "Пустой токен",
        ),
        requires_admin_confirm: True,
      ),
    )
  validate_action_card(bad_preview) |> should.equal(Error(InvalidPreviewDiff))
}

pub fn s16_impact_slice_card_valid_and_empty_rejected_test() {
  let nodes = [
    S16ImpactNode(
      node_id: "proc-01",
      title_ru: "Согласование договора поставки",
      impact_level: DirectImpact,
      has_human_gate: True,
    ),
    S16ImpactNode(
      node_id: "proc-02",
      title_ru: "Контроль подписи по 63-ФЗ",
      impact_level: ComplianceGateImpact,
      has_human_gate: True,
    ),
  ]
  let ok_slice =
    ActionCardEnvelope(
      card_id: "card-s16-01",
      card: S16ImpactSliceCard(
        doc_id: "doc-200",
        affected_nodes: nodes,
        affected_edges_count: 3,
        requires_owner_review: True,
      ),
      allowed_actions: [OpenS16Node("proc-01"), DismissCard],
      contains_raw_html: False,
      dlp_verified: True,
      audit_event_id: "evt-006",
    )
  validate_action_card(ok_slice) |> should.equal(Ok(ok_slice))
  impact_level_wire(DirectImpact) |> should.equal("direct_impact")
  impact_level_wire(ComplianceGateImpact)
  |> should.equal("compliance_gate_impact")

  let empty_slice =
    ActionCardEnvelope(
      ..ok_slice,
      card: S16ImpactSliceCard(
        doc_id: "doc-200",
        affected_nodes: [],
        affected_edges_count: 0,
        requires_owner_review: True,
      ),
    )
  validate_action_card(empty_slice) |> should.equal(Error(EmptyImpactSlice))
}

pub fn action_card_wire_and_russian_titles_no_jargon_test() {
  let s01 =
    S01DraftCard(
      doc_id: "d1",
      title_ru: "Записка",
      target_status: Draft,
      summary_ru: "Текст",
      requires_human_review: True,
      pii_redacted_count: 0,
    )
  let title = card_title_ru(s01)
  string.contains(title, "Черновик") |> should.be_true
  string.contains(title, "Lustre") |> should.be_false
  string.contains(title, "Human Gate") |> should.be_false

  action_wire(OpenDraftInEditor("d1")) |> should.equal("open_draft_in_editor")
  action_wire(SubmitDraftForReview("d1"))
  |> should.equal("submit_draft_for_review")
  action_wire(OpenS16Node("p1")) |> should.equal("open_s16_node")
  action_wire(DismissCard) |> should.equal("dismiss_card")
}
