// Автономный набор тестов полного офлайн-движка FrontierDoc (32/32 модулей Слоя I)
// + проверка русского каталога, Clean-Room гигиены, синтаксиса IIFE-панели и PC-01..PC-12.
// Запуск: node scripts/offline_full_32_test.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import { adr011Retired } from "./adr011_retired.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
if (true) process.exit(adr011Retired({
  script: "offline_full_32_test.mjs",
  legacySources: ["ui/src/offline_rules_bridge.mjs", "ui/src/rule_catalog_ru.mjs"],
  canonicalCoverage: "src/frontier_rules/*.gleam + scripts/docs_as_code_sync.py (109 codes / 32 frontiers) + scripts/mutation_verify.py + packages/ui_lustre/test/frontierdoc_ui_test.gleam"
}));

const {
  ACTIVE_LOCAL_RULES_COUNT,
  ENGINE_VERSION,
  loadedFronts,
  verify_local_dispatch,
  verify_local_vacation,
  verify_local_meeting,
  verify_local_module,
  verify_full_matrix,
  explain_codes,
  list_rule_catalog,
} = await import(path.join(rootDir, "ui/src/offline_rules_bridge.mjs"));

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

// 1. Метаданные движка и каталога
test("Engine metadata: 32/32 modules active, v55.0.0", () => {
  assert.equal(ACTIVE_LOCAL_RULES_COUNT, 32);
  assert.equal(loadedFronts.length, 32);
  assert.equal(ENGINE_VERSION, "55.0.0");
  const cat = list_rule_catalog();
  assert.equal(cat.modules.length, 32);
  assert.equal(cat.domains.length, 6);
  const catIds = new Set(cat.modules.map((m) => m.id));
  for (const m of loadedFronts) {
    assert.ok(catIds.has(m), `Missing catalog entry for ${m}`);
  }
});

// 2. Позитивный + негативный тест для КАЖДОГО из 32 модулей Слоя I (64 проверки)
const MODULE_CASES = [
  ["actor_supervision_frontier", { mailbox_depth: 10, max_mailbox_watermark: 100 }, { mailbox_depth: 500, max_mailbox_watermark: 100 }, "BEAM-MAILBOX-BACKPRESSURE"],
  ["admin_feature_governance_frontier", { core_mandatory_frontiers_disabled: 0 }, { core_mandatory_frontiers_disabled: 1 }, "ADMIN-CORE-FRONTIER-NONBYPASS"],
  ["agent_autonomy_frontier", { ops_used_in_window: 5, max_ops_per_window: 50, tokens_used: 1000, max_tokens_per_doc: 50000 }, { ops_used_in_window: 99, max_ops_per_window: 50, tokens_used: 1000, max_tokens_per_doc: 50000 }, "AI-GOV-RATE-QUOTA"],
  ["agent_threat_vectors_fin_bec_taint_frontier", { op_amount_rub: 10000, agent_24h_accum_rub: 10000, agent_24h_limit_rub: 100000 }, { op_amount_rub: 40000, agent_24h_accum_rub: 80000, agent_24h_limit_rub: 100000 }, "ATK-01-AGGREGATE-VELOCITY-SALAMI"],
  ["agent_threat_vectors_ops_152fz_failclosed_frontier", { nonce_already_seen: false, request_age_seconds: 10, max_nonce_ttl_seconds: 300 }, { nonce_already_seen: true, request_age_seconds: 12, max_nonce_ttl_seconds: 300 }, "ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY"],
  ["archival_package_frontier", { sip_ingest_sha256: "a".repeat(64), aip_stored_sha256: "a".repeat(64) }, { sip_ingest_sha256: "a".repeat(64), aip_stored_sha256: "b".repeat(64) }, "OAIS-AIP-FIXITY"],
  ["archival_transfer_and_destruction_act_frontier", { elapsed_retention_years: 10, normative_retention_years: 5, is_permanent_storage: false }, { elapsed_retention_years: 2, normative_retention_years: 5, is_permanent_storage: false }, "CORP-ARCHIVE-RETENTION-EXPIRY-GATE"],
  ["bpmn_annuity_frontier", { active_outgoing_branches: 1, unhandled_timeout_paths: 0 }, { active_outgoing_branches: 2, unhandled_timeout_paths: 1 }, "BPMN2-GATEWAY-DETERMINISM"],
  ["contract_slop_frontier", { title: "Распоряжение о поставке оборудования", body_text: "Утвердить поставку комплекта датчиков на узел Северный-Синтез.", amount_sesterces: 50000, role_id: "gallia" }, { title: "[TBD] Черновик", body_text: "TODO", amount_sesterces: 50000, role_id: "gallia" }, "AI-ANTISLOP-SIGNAL"],
  ["convoy_platooning_frontier", { convoy_speed_kmh: 60, joining_car_speed_kmh: 60, gap_meters: 80, min_safe_gap_meters: 50 }, { convoy_speed_kmh: 60, joining_car_speed_kmh: 60, gap_meters: 15, min_safe_gap_meters: 50 }, "CONVOY-TAIL-JOIN-KINEMATICS"],
  ["counterfactual_patch_synthesizer_frontier", { p99_raw_minutes: 90, p99_patched_minutes: 45, sla_limit_minutes: 60 }, { p99_raw_minutes: 90, p99_patched_minutes: 80, sla_limit_minutes: 60 }, "CPS-INVERSE-P99-CONVERGENCE"],
  ["cqrs_event_sourcing_frontier", { expected_stream_version: 4, actual_stream_version: 4 }, { expected_stream_version: 4, actual_stream_version: 5 }, "CQRS-OCC-CONCURRENCY"],
  ["crew_briefing_tra_frontier", { requires_briefing: true, crew_briefed_ack: true, deadline_expired: false }, { requires_briefing: true, crew_briefed_ack: false, deadline_expired: true }, "CORP-BRIEFING-SHIFT-ADMISSION-LOCK"],
  ["dispatch_frontier", { ack_sla_hours: 24, retention_years: 5 }, { ack_sla_hours: 0, retention_years: 0 }, "SLA-OR-RETENTION"],
  ["dlp_clearance_frontier", { title: "План работ", body_text: "Согласовать план ремонта на декабрь." }, { title: "Ключи", body_text: "PRIVATE_KEY -----BEGIN RSA PRIVATE_KEY-----" }, "AI-DLP-REDACTION"],
  ["doc_graph_frontier", { doc_id: "C-1", parent_doc_id: "P-1", parent_is_broadcasted: true }, { doc_id: "C-1", parent_doc_id: "P-1", parent_is_broadcasted: false }, "MOREQ-DOC-GRAPH"],
  ["easd_workflow_frontier", { confirmed_participants: 4, required_quorum: 3, duplicate_rsvp_events: 0, has_agenda_link: true }, { confirmed_participants: 2, required_quorum: 3, duplicate_rsvp_events: 0, has_agenda_link: true }, "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM"],
  ["edms_ux_redline_hierarchy_frontier", { unacknowledged_smart_deltas: 0, redline_diff_inspected: true }, { editor_revision: 2, unacknowledged_smart_deltas: 2, redline_diff_inspected: false }, "EASD-REDLINE-DIFF-SMART-LOCK"],
  ["eidas_signature_frontier", { signing_unix: 1000, tsa_token_unix: 1010, max_drift_seconds: 300 }, { signing_unix: 1000, tsa_token_unix: 1900, max_drift_seconds: 300 }, "RFC3161-TSA-DRIFT"],
  ["ffi_iot_boundary_frontier", { payload_bytes: 512, max_frame_bytes: 4096, verified_decoder_tag: true }, { payload_bytes: 9000, max_frame_bytes: 4096, verified_decoder_tag: true }, "GLEAM-FFI-BOUNDARY-GUARD"],
  ["goal_seek_rebalancer_frontier", { directive_acts_in_batch: 0, delegated_microtasks_count: 5, max_task_amount_rub: 5000, mchd_auto_limit_rub: 100000 }, { directive_acts_in_batch: 2, delegated_microtasks_count: 5, max_task_amount_rub: 5000, mchd_auto_limit_rub: 100000 }, "GOALSEEK-AI-BATCH-MCHD-SAFE"],
  ["human_workload_feasibility_frontier", { total_required_minutes: 300, available_window_minutes: 480 }, { total_required_minutes: 700, available_window_minutes: 480 }, "WORKLOAD-CAPACITY-FEASIBILITY"],
  ["legal_hold_frontier", { legal_hold: false }, { legal_hold: true, action: "revoke" }, "MOREQ-LEGAL-HOLD-FREEZE"],
  ["lifecycle_frontier", { from_status: "draft", to_status: "broadcasted" }, { from_status: "revoked", to_status: "broadcasted" }, "MOREQ-LIFECYCLE-FSM"],
  ["medo_etran_mchd_clearing_frontier", { upd_format_version_x100: 503, mchd_cprr_active: true, upd_amount_rub: 10000, mchd_max_limit_rub: 100000 }, { upd_format_version_x100: 503, mchd_cprr_active: false, upd_amount_rub: 10000, mchd_max_limit_rub: 100000 }, "FNS-970-UPD-MCHD003-CPRR-GATE"],
  ["monte_carlo_process_twin_frontier", { before_after_models_built: true, unresolved_agent_questions: 0, process_nodes_mutated: 2 }, { before_after_models_built: false, unresolved_agent_questions: 3, process_nodes_mutated: 2 }, "PROC-TWIN-BEFORE-AFTER-DELTA"],
  ["opaque_permit_frontier", { doc_id: "D-1", canonical_fingerprint: "sha256-ok", active_violations_count: 0, ed25519_key_id: "zed-key-1" }, { doc_id: "D-1", canonical_fingerprint: "sha256-ok", active_violations_count: 2, ed25519_key_id: "zed-key-1" }, "GLEAM-OPAQUE-PERMIT"],
  ["order_distribution_frontier", { visa_exemplar_hash: "h1", signed_exemplar_hash: "h1", post_visa_edits_count: 0 }, { visa_exemplar_hash: "h1", signed_exemplar_hash: "h2", post_visa_edits_count: 1 }, "EASD-SIGNED-VISA-EXEMPLAR-MATCH"],
  ["sap_migration_sandbox_frontier", { sandbox_tier: 2, cold_start_ms: 80, max_tier_cold_start_ms: 150, host_kernel_shared_docker: false, network_egress_denied: true }, { sandbox_tier: 2, cold_start_ms: 80, max_tier_cold_start_ms: 150, host_kernel_shared_docker: true, network_egress_denied: true }, "ISO42001-SANDBOX-TIER-ISOLATION"],
  ["semantic_clause_frontier", { master_corridor: "NORTH-1", child_corridor: "NORTH-1", master_max_penalty_bps: 500, child_penalty_bps: 200 }, { master_corridor: "NORTH-1", child_corridor: "SOUTH-9", master_max_penalty_bps: 500, child_penalty_bps: 900 }, "MOREQ-SEMANTIC-CONFLICT"],
  ["smart_normative_dag_frontier", { replaces_existing_doc: true, old_doc_still_active: false, superseded_archived: true }, { replaces_existing_doc: true, old_doc_still_active: true, superseded_archived: false }, "SMART-DOC-SUPERSEDE-CASCADE"],
  ["structured_authoring_frontier", { raw_style_tags_count: 0, manual_layout_tokens_count: 0 }, { raw_style_tags_count: 3, manual_layout_tokens_count: 2 }, "SCA-AST-ZERO-MANUAL-STYLE"],
];

assert.equal(MODULE_CASES.length, 32, "Must cover all 32 modules");

for (const [mod, passParams, failParams, expectedCode] of MODULE_CASES) {
  test(`[PASS] ${mod}`, () => {
    const r = verify_local_module(mod, passParams);
    assert.equal(r.allowed, true, `${mod} pass case failed: ${JSON.stringify(r)}`);
  });
  test(`[FAIL] ${mod}`, () => {
    const r = verify_local_module(mod, failParams);
    assert.equal(r.allowed, false, `${mod} fail case unexpectedly passed`);
    assert.ok(r.reason_codes.length > 0, `${mod} returned no reason codes`);
    if (expectedCode !== "SLA-OR-RETENTION") {
      assert.ok(r.reason_codes.includes(expectedCode), `${mod} expected ${expectedCode}, got ${r.reason_codes}`);
    }
    assert.ok(r.diagnostics.length > 0 && r.diagnostics[0].fix.length > 5, `${mod} missing Russian fix guide`);
  });
}

// 3. Полная матрица verify_full_matrix на 32/32
test("verify_full_matrix evaluates all 32 modules in one pass", () => {
  const cleanBundle = Object.fromEntries(MODULE_CASES.map(([m, passP]) => [m, passP]));
  const r = verify_full_matrix(cleanBundle);
  assert.equal(r.allowed, true);
  assert.equal(r.checked_modules, 32);
  assert.equal(r.total_modules, 32);
});

// 4. Сквозные сценарии parity_corpus.json (PC-06..PC-12 + dispatch + diagnostics)
test("Dispatch + ATK-01/02/03/10 + Vacation + Meeting parity", () => {
  const r1 = verify_local_dispatch({ op_amount_rub: 40000, agent_24h_spent_rub: 80000, agent_24h_limit_rub: 100000 });
  assert.equal(r1.allowed, false);
  assert.ok(r1.reason_codes.includes("ATK-01-AGGREGATE-VELOCITY-SALAMI"));

  const r2 = verify_local_dispatch({ days_since_requisite_change: 1, cooling_period_days: 7, human_2fa_confirmed: false });
  assert.equal(r2.allowed, false);
  assert.ok(r2.reason_codes.includes("ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD"));

  const r3 = verify_local_dispatch({ taint_touches_sink: true });
  assert.equal(r3.allowed, false);
  assert.ok(r3.reason_codes.includes("ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT"));

  const r4 = verify_local_dispatch({ nonce_seen: true, request_age_sec: 12, max_ttl_sec: 300 });
  assert.equal(r4.allowed, false);
  assert.ok(r4.reason_codes.includes("ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY"));

  const r5 = verify_local_vacation({ req_start_day: 10, req_end_day: 24, exist_start_day: 30, exist_end_day: 40, has_deputy: false, deputy_on_vacation: false });
  assert.equal(r5.allowed, false);
  assert.ok(r5.reason_codes.includes("ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY"));

  const r6 = verify_local_meeting({ confirmed_participants: 2, required_quorum: 3, duplicate_rsvp: 0, has_agenda_link: true });
  assert.equal(r6.allowed, false);
  assert.ok(r6.reason_codes.includes("EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM"));
});

// 5. Проверка синтаксиса IIFE-панели и Clean-Room гигиены (0 запрещённых слов)
test("Rule Inspector Panel IIFE syntax + Clean-Room hygiene check", () => {
  const files = [
    "ui/src/rule_catalog_ru.mjs",
    "ui/src/offline_rules_bridge.mjs",
    "priv/ui/rule_inspector_panel.js",
  ];
  const banned = [
    "турникет",
    "нитка графика",
    "€",
    "ОАО \"\u0420\u0416\u0414\"",
    "\u041a\u0440\u0430\u0441\u0416\u0414",
    "ст. \u0423\u0436\u0443\u0440",
  ];
  for (const rel of files) {
    const content = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(rootDir, rel) : path.join(rootDir, rel), "utf8");
    const lower = content.toLowerCase();
    for (const word of banned) {
      assert.ok(!lower.includes(word.toLowerCase()), `Clean-Room violation "${word}" in ${rel}`);
    }
  }
  const panelCode = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/rule_inspector_panel.js"), "utf8");
  new vm.Script(panelCode, { filename: "rule_inspector_panel.js" });
  const diags = explain_codes(["ATK-01-AGGREGATE-VELOCITY-SALAMI", "MOREQ-LEGAL-HOLD-FREEZE"]);
  assert.equal(diags.length, 2);
});

console.log(`OFFLINE_FULL_32_TEST_OK passed=${passed} modules=32/32 version=${ENGINE_VERSION}`);
