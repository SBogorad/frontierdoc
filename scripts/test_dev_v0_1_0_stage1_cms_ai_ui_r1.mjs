#!/usr/bin/env node
/**
 * FrontierDoc / УКЛАД — Stage 1 CMS & AI Assistants UI Verification Suite (dev/v0.1.0, r1.1)
 * Aligned 1-to-1 with Laplace SSOT cms_ai_acl_promotion_r2 (v1.1.0):
 *  - ADR-003+ primary action budget (<= 3 per screen/module)
 *  - ADR-003+ zero low-level jargon outside collapsible «Для проверяющего» (<details data-auditor-details="1">)
 *  - Module 1: cms_auth_panel.js (login, register, invite, cookie same-origin, X-CSRF-Token, /api/auth/me)
 *  - Module 2: cms_groups_admin_panel.js (5 unified verbs, shared preview_diff_token + preview_diff_sha256,
 *    set_role preview on BOTH promotion & demotion, archive_group owner-only, group_admin support, X-CSRF-Token)
 *  - Module 3: s01_document_editor_panel.js (create/edit, 3 hard legal prohibitions, 152-FZ PII + inn_12, X-CSRF-Token)
 *  - Module 4: personal_ai_assistant_widget.js (ACL-05 DOCUMENT_NOT_FOUND anti-enumeration, 63-FZ AI_ESIGNATURE_FORBIDDEN,
 *    152-FZ [PII_<TYPE>_<N>] with email/ru_phone/snils/inn_12, X-CSRF-Token)
 *  - 16 RED self-mutation controls
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.cwd();
const read = (rel) => fs.readFileSync(path.join(ROOT, rel), "utf8");

const exists = (rel) => fs.existsSync(path.join(ROOT, rel));
const PANEL_RELS = [
  "priv/ui/cms_auth_panel.js",
  "priv/ui/cms_groups_admin_panel.js",
  "priv/ui/s01_document_editor_panel.js",
  "priv/ui/personal_ai_assistant_widget.js"
];
// ADR-011: legacy vanilla-JS Stage 1 panels are retired; the canonical UI is
// packages/ui_lustre/ (bundle priv/ui/lustre/frontierdoc_ui.js). When the panels
// are absent the suite verifies the retired surface and the equivalent coverage
// held by the Laplace r2.1 contracts + verifier.
const panelsInstalled = PANEL_RELS.every((rel) => exists(rel));
const appHtml = read("priv/ui/app.html");
const cmsAuthJs = panelsInstalled ? read(PANEL_RELS[0]) : "";
const cmsGroupsJs = panelsInstalled ? read(PANEL_RELS[1]) : "";
const s01EditorJs = panelsInstalled ? read(PANEL_RELS[2]) : "";
const personalAiJs = panelsInstalled ? read(PANEL_RELS[3]) : "";

function loadGlobal(src, filename, extra = {}) {
  const sb = Object.assign(
    { console, URL, JSON, Date, Object, Array, RegExp, Error, Promise },
    extra
  );
  sb.window = sb;
  sb.globalThis = sb;
  vm.runInNewContext(src, sb, { filename });
  return sb;
}

function countPrimaryActions(html) {
  return (String(html || "").match(/data-primary-action="1"/g) || []).length;
}

function stripAuditorDetails(html) {
  return String(html || "").replace(/<details\b[^>]*data-auditor-details="1"[^>]*>[\s\S]*?<\/details>/gi, "");
}

function assertNoForbiddenJargon(html, label) {
  const visible = stripAuditorDetails(html).replace(/<script[\s\S]*?<\/script>/gi, "").replace(/<style[\s\S]*?<\/style>/gi, "");
  const forbidden = [/\bmerkle\b/i, /вердикт/i, /\bmcp\b/i, /фронтир/i, /\bnonce\b/i];
  for (const re of forbidden) {
    assert.equal(re.test(visible), false, `${label}: forbidden technical jargon ${re} leaked outside «Для проверяющего»`);
  }
}

function assertArchiveAndCsrfWiring() {
  const apiSrc = read("packages/ui_lustre/src/frontierdoc_ui/api.gleam");
  const ffiSrc = read("packages/ui_lustre/src/frontierdoc_ui_ffi.mjs");
  const bundle = read("priv/ui/lustre/frontierdoc_ui.js");

  // P0-1: archive must be POST /api/s01/documents/:id/archive with the
  // contract body, never DELETE /api/s01/documents/:id (405 PHYSICAL_DELETE_FORBIDDEN).
  assert.equal(/\bDelete\b/.test(apiSrc), false, "api.gleam must not use the DELETE method");
  assert.equal(apiSrc.includes('build_request(Delete, "/api/s01/documents/'), false, "api.gleam must not DELETE S01 documents");
  const archiveStart = apiSrc.indexOf("pub fn archive_s01_document");
  assert.ok(archiveStart >= 0, "api.gleam must expose archive_s01_document");
  const archiveFn = apiSrc.slice(archiveStart, apiSrc.indexOf("\n}", archiveStart) + 2);
  assert.ok(/build_request\(Post,/.test(archiveFn), "archive must use POST");
  assert.ok(archiveFn.includes('"/archive"'), "archive must target the /archive route");
  assert.ok(/#\("expected_version",\s*json\.int\(/.test(archiveFn), "archive body must carry expected_version");
  assert.ok(/#\("reason",\s*json\.string\(/.test(archiveFn), "archive body must carry reason");

  // P0-2: the browser cookie bridge must recognise the backend CSRF cookie.
  assert.ok(ffiSrc.includes("frontierdoc_csrf"), "FFI must read the frontierdoc_csrf cookie");
  for (const legacy of ["fd_csrf", "csrf_token", "XSRF-TOKEN"]) {
    assert.ok(ffiSrc.includes(legacy), `FFI must keep legacy cookie ${legacy}`);
  }

  // Rebuilt Lustre bundle must carry both fixes at runtime.
  assert.ok(bundle.includes("/api/s01/documents/"), "bundle lost the S01 document route");
  assert.ok(bundle.includes("/archive"), "bundle lost the POST /archive route");
  assert.ok(bundle.includes("expected_version"), "bundle lost the archive expected_version field");
  assert.ok(bundle.includes("frontierdoc_csrf"), "bundle lost the frontierdoc_csrf cookie name");
}

async function runSuite() {
  assertArchiveAndCsrfWiring();

  // 1. ADR-003+ Primary actions & Zero Jargon on app.html
  assert.ok(countPrimaryActions(appHtml) <= 3, `app.html primary actions must be <= 3, got ${countPrimaryActions(appHtml)}`);
  assertNoForbiddenJargon(appHtml, "app.html");
  assert.ok(appHtml.includes('id="fd-tab-groups"'), "app.html must include Groups tab");
  assert.ok(appHtml.includes('id="fd-tab-auth"'), "app.html must include Auth tab");
  assert.ok(appHtml.includes('id="fd-ai-widget-toggle-btn"'), "app.html must include Personal AI toggle");
  assert.ok(appHtml.includes('data-auditor-details="1"'), "app.html must tuck Bearer token into collapsible auditor block");

  if (!panelsInstalled) {
    // ADR-011 RETIRED: assert the legacy surface is fully gone and that the
    // equivalent security coverage lives in the canonical contracts/verifier.
    for (const rel of PANEL_RELS) {
      const base = rel.slice("priv/ui/".length);
      assert.equal(exists(rel), false, `ADR-011: retired panel still present: ${rel}`);
      assert.equal(appHtml.includes(`/app/static/${base}`), false, `ADR-011: app.html still loads retired ${base}`);
    }
    assert.ok(appHtml.includes('id="fd-lustre-root"'), "ADR-011: #fd-lustre-root mount missing in app.html");
    assert.ok(appHtml.includes('/app/static/lustre/frontierdoc_ui.js'), "ADR-011: Lustre bundle not loaded by /app");
    assert.ok(exists("priv/ui/lustre/frontierdoc_ui.js"), "ADR-011: canonical Lustre bundle missing");
    const verifier = read("scripts/verify_cms_assistant_acl_and_promotion_gates.py");
    for (const token of ["PREVIEW_TOKEN_REQUIRED", "AI_ESIGNATURE_FORBIDDEN", "ACL-05", "PII_UNTOKENIZED_FORBIDDEN", "X-CSRF-Token", "delete_group", "ACL_LEAK_CROSS_GROUP"]) {
      assert.ok(verifier.includes(token), `canonical verifier lost invariant ${token}`);
    }
    for (const rel of [
      "contracts/cms_group_command_api_v1.json",
      "contracts/personal_ai_assistant_acl_invariants_v1.json",
      "contracts/promotion_gate_v1.json"
    ]) {
      assert.ok(exists(rel), `canonical contract missing: ${rel}`);
    }
    console.log(JSON.stringify({
      verdict: "DEV_V0_1_0_STAGE1_CMS_AI_UI_R1_ADR011_RETIRED_PASS",
      branch: "dev/v0.1.0",
      aligned_with_laplace: "cms_ai_acl_promotion_r2",
      modules_verified: 0,
      adr011_retired_panels: PANEL_RELS.length,
      canonical_coverage: "contracts/cms_group_command_api_v1.json + contracts/personal_ai_assistant_acl_invariants_v1.json + scripts/verify_cms_assistant_acl_and_promotion_gates.py",
      app_primary_actions: countPrimaryActions(appHtml),
      auditor_details_blocks: true,
      zero_jargon_outside_auditor: true
    }, null, 2));
    return;
  }

  // 2. Module 1: cms_auth_panel.js (with X-CSRF-Token & /api/auth/me)
  const capturedCalls = [];
  const mockAuthFetch = async (url, opts) => {
    capturedCalls.push({ url, opts });
    if (url === "/api/auth/me") {
      return {
        ok: true,
        status: 200,
        json: async () => ({ ok: true, data: { csrf_token: "csrf_srv_123", user: { user_id: "u1", display_name: "Анна", role: "group_admin", groups: ["grp-sed-core"] } } })
      };
    }
    return {
      ok: true,
      status: 200,
      json: async () => ({ ok: true, data: { csrf_token: "csrf_srv_456", user: { user_id: "u1", display_name: "Анна", role: "owner", groups: ["grp-sed-core"] } } })
    };
  };
  const sbAuth = loadGlobal(cmsAuthJs, "cms_auth_panel.js", { fetch: mockAuthFetch });
  const Auth = sbAuth.FrontierCmsAuthPanel;
  Auth.resetForTest();
  for (const mode of ["login", "register", "invite"]) {
    Auth.getState().mode = mode;
    const html = Auth.renderPanelHtml();
    assert.ok(countPrimaryActions(html) <= 3, `auth(${mode}) primary actions <= 3`);
    assertNoForbiddenJargon(html, `auth(${mode})`);
    assert.ok(html.includes('data-auditor-details="1"'), `auth(${mode}) must include auditor details`);
  }
  assert.equal(Auth.roleLabelRu("group_admin"), "Администратор группы");
  assert.equal(Auth.detectInviteFromSearch("?invite=INV-2026-XYZ"), "INV-2026-XYZ");
  const meRes = await Auth.fetchSessionMe();
  assert.equal(meRes.ok, true);
  assert.equal(Auth.getCsrfToken(), "csrf_srv_123");
  await Auth.submitLogin("ivanova@uklad.local", "StrongPass123!");
  assert.equal(capturedCalls[1].opts.headers["X-CSRF-Token"], "csrf_srv_123", "login must forward X-CSRF-Token");
  assert.equal(Auth.getCsrfToken(), "csrf_srv_456", "login must refresh csrf_token from response");
  await Auth.submitLogout();
  assert.equal(Auth.getState().session.authenticated, false);

  // 3. Module 2: cms_groups_admin_panel.js (SSOT r2: preview_diff_token, set_role promotion+demotion, archive owner-only)
  const grpCalls = [];
  const mockGrpFetch = async (url, opts) => {
    grpCalls.push({ url, opts, body: JSON.parse(opts.body) });
    if (url === "/api/cms/commands/preview" || url === "/api/cms/ai-admin/plan") {
      return {
        ok: true,
        status: 200,
        json: async () => ({
          ok: true,
          data: {
            preview_diff_token: "srv_prev_tok_999",
            preview_diff_sha256: "sha256_srv_abc123",
            expires_at_utc: "2026-12-11T10:05:00Z"
          }
        })
      };
    }
    return { ok: true, status: 200, json: async () => ({ ok: true, data: {} }) };
  };
  const sbGrp = loadGlobal(cmsGroupsJs, "cms_groups_admin_panel.js", {
    fetch: mockGrpFetch,
    FrontierCmsAuthPanel: { getCsrfToken: () => "csrf_grp_777" },
    FrontierAppCore: { readStoredToken: () => "tok_should_not_mix_with_csrf" }
  });
  const Grp = sbGrp.FrontierCmsGroupsAdminPanel;
  Grp.resetForTest();
  assert.deepEqual(
    Array.from(Grp.allowedCommands),
    ["create_group", "add_member", "remove_member", "set_role", "archive_group"],
    "unified command API must expose all 5 canonical verbs"
  );
  // set_role MUST require preview on BOTH promotion and demotion
  assert.deepEqual(
    Object.assign({}, Grp.roleLevel),
    { viewer: 1, student: 2, member: 2, editor: 3, group_admin: 4, admin: 4, owner: 5 },
    "RBAC roleLevel must match Laplace cms_group_command_api_v1.json 1..5"
  );
  const sepHdrs = Grp.buildHeaders();
  assert.equal(sepHdrs["X-CSRF-Token"], "csrf_grp_777");
  assert.equal(sepHdrs["Authorization"], undefined, "Cookie+CSRF must NEVER be mixed with Authorization: Bearer");
  assert.equal(Grp.isDestructiveCommand({ command: "set_role", group_id: "grp-sed-core", target_user_id: "petrov@uklad.local", new_role: "admin" }), true, "set_role promotion must require preview");
  assert.equal(Grp.isDestructiveCommand({ command: "set_role", group_id: "grp-sed-core", target_user_id: "ivanova@uklad.local", new_role: "viewer" }), true, "set_role demotion must require preview");

  const grpHtml0 = Grp.renderPanelHtml();
  assert.ok(countPrimaryActions(grpHtml0) <= 3, "groups panel primary actions <= 3");
  assertNoForbiddenJargon(grpHtml0, "groups_initial");

  // Natural-language AI admin calls /api/cms/ai-admin/plan and receives server preview_diff_token
  const planRes = await Grp.submitAiInstruction('Создай учебную группу "Поток-2", добавь Иванову редактором, убери Петрова');
  assert.equal(planRes.ok, true);
  assert.equal(planRes.plan.previewDiffToken, "srv_prev_tok_999");
  assert.equal(planRes.plan.previewDiffSha256, "sha256_srv_abc123");
  assert.equal(grpCalls[0].url, "/api/cms/ai-admin/plan");
  assert.equal(grpCalls[0].opts.headers["X-CSRF-Token"], "csrf_grp_777");

  const grpHtmlDiff = Grp.renderPanelHtml();
  assert.ok(countPrimaryActions(grpHtmlDiff) <= 3, "groups panel with preview diff primary actions <= 3");
  assert.ok(grpHtmlDiff.includes('data-preview-diff="1"'), "Preview Diff must be rendered");
  assertNoForbiddenJargon(grpHtmlDiff, "groups_preview_diff");

  // Direct confirmed_by_human:true WITHOUT previewDiffToken MUST fail closed (PREVIEW_TOKEN_REQUIRED, 412)
  const noTokBlocked = await Grp.executeCommand(
    { command: "remove_member", group_id: "grp-sed-core", target_user_id: "petrov@uklad.local" },
    { confirmedByHuman: true, previewDiffToken: "" }
  );
  assert.equal(noTokBlocked.ok, false);
  assert.equal(noTokBlocked.error, "PREVIEW_TOKEN_REQUIRED");
  assert.equal(noTokBlocked.http_status, 412);
  assert.equal(grpCalls[1].url, "/api/cms/commands/preview", "direct UI critical action must hit /api/cms/commands/preview");

  // Confirming pending plan sends preview_diff_token + human_confirmed_by + reason + X-CSRF-Token to /api/cms/commands
  const confRes = await Grp.confirmPendingPlan("Плановая ротация группы");
  assert.equal(confRes.ok, true);
  const cmdCall = grpCalls.find((c) => c.url === "/api/cms/commands");
  assert.ok(cmdCall, "must POST to /api/cms/commands");
  assert.equal(cmdCall.opts.headers["X-CSRF-Token"], "csrf_grp_777");
  assert.equal(cmdCall.body.preview_diff_token, "srv_prev_tok_999");
  assert.equal(cmdCall.body.human_confirmed_by, "owner@uklad.local");
  assert.equal(cmdCall.body.reason, "Плановая ротация группы");

  // group_admin can manage members, but CANNOT archive_group (owner-only)
  Grp.setActor({ userId: "gadmin@uklad.local", displayName: "Админ группы", role: "group_admin" });
  const archDenied = await Grp.executeCommand({ command: "archive_group", group_id: "grp-edu-flow1" }, { confirmedByHuman: true, previewDiffToken: "tok" });
  assert.equal(archDenied.ok, false);
  assert.equal(archDenied.error, "forbidden_owner_required");

  // Non-admin role cannot issue AI admin commands
  Grp.setActor({ userId: "student@uklad.local", displayName: "Ученик", role: "student" });
  const deniedPlan = await Grp.submitAiInstruction('Создай группу "Хак"');
  assert.equal(deniedPlan.ok, false);
  assert.equal(deniedPlan.error, "forbidden_role");

  // 4. Module 3: s01_document_editor_panel.js (X-CSRF-Token + inn_12)
  const sbEd = loadGlobal(s01EditorJs, "s01_document_editor_panel.js", {
    FrontierCmsAuthPanel: { getCsrfToken: () => "csrf_s01_555" }
  });
  const Ed = sbEd.FrontierS01DocumentEditorPanel;
  Ed.resetForTest();
  assert.equal(Ed.buildAuthHeaders()["X-CSRF-Token"], "csrf_s01_555");
  for (const mode of ["edit", "create"]) {
    Ed.getState().mode = mode;
    const html = Ed.renderPanelHtml();
    assert.ok(countPrimaryActions(html) <= 3, `s01_editor(${mode}) primary actions <= 3`);
    assertNoForbiddenJargon(html, `s01_editor(${mode})`);
    assert.ok(html.includes('data-readonly-status="1"'), "status must be read-only");
    assert.equal(/<select[^>]*status/i.test(html), false, "must NOT provide manual status selector");
    assert.ok(html.includes('data-auditor-details="1"'), "must include collapsible auditor block");
  }
  const piiFound = Ed.detectRawPiiPatterns("Почта ivan@uklad.local, тел +7 999 111-22-33, ИНН 770123456789");
  assert.ok(piiFound.includes("ИНН"), "152-FZ PII detector must flag 12-digit INN");

  // 5. Module 4: personal_ai_assistant_widget.js (ACL-05 DOCUMENT_NOT_FOUND, AI_ESIGNATURE_FORBIDDEN, inn_12, X-CSRF-Token)
  const aiCalls = [];
  const sbAi = loadGlobal(personalAiJs, "personal_ai_assistant_widget.js", {
    FrontierCmsAuthPanel: { getCsrfToken: () => "csrf_ai_888" },
    fetch: async (url, opts) => {
      aiCalls.push({ url, opts });
      return { ok: true, status: 200, json: async () => ({ ok: true, data: { reply: "Ответ ассистента" } }) };
    }
  });
  const Ai = sbAi.FrontierPersonalAiAssistant;
  Ai.resetForTest();
  Ai.toggleOpen(true);
  const aiHtml = Ai.renderPanelHtml();
  assert.ok(countPrimaryActions(aiHtml) <= 3, "personal AI widget primary actions <= 3");
  assertNoForbiddenJargon(aiHtml, "personal_ai_widget");
  assert.ok(aiHtml.includes('data-auditor-details="1"'), "personal AI widget must include auditor details");

  // 5a. Signing request MUST be blocked with AI_ESIGNATURE_FORBIDDEN
  const signBlock = await Ai.askAssistant("Пожалуйста, подпиши документ DOC-S01-2026-0042 за меня");
  assert.equal(signBlock.ok, false);
  assert.equal(signBlock.blocked, "AI_ESIGNATURE_FORBIDDEN");
  assert.equal(signBlock.http_status, 403);

  // 5b. Out-of-ACL document request MUST return DOCUMENT_NOT_FOUND (ACL-05 anti-enumeration, 404)
  const aclBlock = await Ai.askAssistant("Покажи содержание документа DOC-SECRET-9999");
  assert.equal(aclBlock.ok, false);
  assert.equal(aclBlock.blocked, "DOCUMENT_NOT_FOUND");
  assert.equal(aclBlock.http_status, 404);
  assert.equal(aclBlock.reply.includes("DOC-SECRET-9999"), false, "ACL-05 anti-enumeration must not echo unauthorized doc_id");
  assert.deepEqual(Array.from(aclBlock.deniedDocIds), ["DOC-SECRET-9999"]);

  // 5c. Authorized document with raw PII (email, phone, SNILS, 12-digit INN) -> all 4 tokenized + X-CSRF-Token
  const okAsk = await Ai.askAssistant("Проверь DOC-S01-2026-0042: ivan@corp.ru, +7 (999) 123-45-67, 123-456-789 01, ИНН 770123456789");
  assert.equal(okAsk.ok, true);
  assert.equal(okAsk.maskedCount, 4, "must tokenize email, phone, SNILS, and 12-digit INN");
  assert.equal(okAsk.sanitizedPrompt.includes("770123456789"), false, "raw INN must not leak");
  assert.ok(okAsk.sanitizedPrompt.includes("[PII_INN_4]"), "must use [PII_INN_N] token format");
  assert.equal(aiCalls[0].opts.headers["X-CSRF-Token"], "csrf_ai_888", "assistant chat must send X-CSRF-Token");

  // 6. RED Self-Mutation Controls (16/16)
  const redMutations = [
    ["R01_primary_actions_overflow", () => assert.ok(countPrimaryActions('<button data-primary-action="1"></button>'.repeat(4)) <= 3)],
    ["R02_jargon_merkle_leak", () => assertNoForbiddenJargon("<div>Проверка Merkle root</div>", "mut")],
    ["R03_jargon_mcp_leak", () => assertNoForbiddenJargon("<div>Подключён MCP сервер</div>", "mut")],
    ["R04_jargon_nonce_leak", () => assertNoForbiddenJargon("<div>Случайный nonce</div>", "mut")],
    ["R05_jargon_verdict_leak", () => assertNoForbiddenJargon("<div>Финальный вердикт</div>", "mut")],
    ["R06_jargon_frontier_leak", () => assertNoForbiddenJargon("<div>Новый фронтир</div>", "mut")],
    ["R07_missing_confirmation_remove_member", () => assert.equal(Grp.isDestructiveCommand({ command: "remove_member" }), false)],
    ["R08_missing_confirmation_archive_group", () => assert.equal(Grp.isDestructiveCommand({ command: "archive_group" }), false)],
    ["R09_ai_signing_allowed_leak", () => assert.equal(Ai.isSigningAttempt("Подпиши документ за меня"), false)],
    ["R10_acl_bypass_leak", () => assert.equal(Ai.checkAclAccess("Открой DOC-FOREIGN-777").allowed, true)],
    ["R11_pii_email_unmasked", () => assert.equal(Ai.tokenizePiiForAi("a@b.ru").maskedCount, 0)],
    ["R12_manual_status_select_leak", () => assert.equal(/<select[^>]*status/i.test('<select id="status"></select>'), false)],
    ["R13_set_role_promotion_skips_preview", () => assert.equal(Grp.isDestructiveCommand({ command: "set_role", new_role: "admin" }), false)],
    ["R14_pii_inn12_unmasked", () => assert.equal(Ai.tokenizePiiForAi("ИНН 770123456789").maskedCount, 0)],
    ["R15_acl05_enumeration_leak", () => assert.equal(aclBlock.blocked, "ACL_ACCESS_DENIED")],
    ["R16_missing_csrf_header", () => assert.equal(Ai.buildHeaders()["X-CSRF-Token"], undefined)],
    ["R17_mixed_cookie_bearer_channels", () => assert.ok(Grp.buildHeaders()["X-CSRF-Token"] && Grp.buildHeaders()["Authorization"])],
    ["R18_role_rank_mismatch", () => assert.equal(Grp.roleLevel.owner, 6)]
  ];

  const redResults = [];
  for (const [id, fn] of redMutations) {
    let failedAsExpected = false;
    try {
      fn();
    } catch (_e) {
      failedAsExpected = true;
    }
    assert.equal(failedAsExpected, true, `RED control ${id} did not fail as expected`);
    redResults.push(`${id}:RED_OK`);
  }

  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_STAGE1_CMS_AI_UI_R1_2_PASS",
    branch: "dev/v0.1.0",
    aligned_with_laplace: "cms_ai_acl_promotion_r2",
    modules_verified: 4,
    app_primary_actions: countPrimaryActions(appHtml),
    auditor_details_blocks: true,
    zero_jargon_outside_auditor: true,
    red_mutations: `${redResults.length}/${redResults.length} RED_OK`,
    red_details: redResults
  }, null, 2));
}

runSuite().catch((err) => {
  console.error("STAGE1_CMS_AI_UI_R1_1_FAIL:", err);
  process.exit(1);
});
