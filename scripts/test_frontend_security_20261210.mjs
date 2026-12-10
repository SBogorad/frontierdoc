#!/usr/bin/env node
/**
 * FrontierDoc frontend security regression suite (Stage 1 CMS & AI UI, dev/v0.1.0).
 *
 * Verifies WEB-01..WEB-06 on the active Calm UI core (priv/ui/app.html,
 * app_core.js, cms_auth_panel.js, cms_groups_admin_panel.js,
 * s01_document_editor_panel.js, personal_ai_assistant_widget.js,
 * s01_document_card_preview.js, s16_process_graph_panel.js, sw.js)
 * and isolated showcase (priv/historical_1885/imperial_year_1885_panel_v0_2.js),
 * and enforces removal of legacy vulnerable surfaces.
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.cwd();
const read = (rel) => fs.readFileSync(path.join(ROOT, rel), "utf8");
const exists = (rel) => fs.existsSync(path.join(ROOT, rel));

const appHtml = read("priv/ui/app.html");
const appCore = read("priv/ui/app_core.js");
// ADR-011: the four Stage 1 vanilla-JS panels are retired; their security
// assertions are preserved by the canonical Lustre sources and by the Laplace
// r2.1 contracts/verifier. Keep the checks conditional so remaining active
// core sources are still fully verified.
const cmsAuthJs = exists("priv/ui/cms_auth_panel.js") ? read("priv/ui/cms_auth_panel.js") : "";
const cmsGroupsJs = exists("priv/ui/cms_groups_admin_panel.js") ? read("priv/ui/cms_groups_admin_panel.js") : "";
const s01EditorJs = exists("priv/ui/s01_document_editor_panel.js") ? read("priv/ui/s01_document_editor_panel.js") : "";
const personalAiJs = exists("priv/ui/personal_ai_assistant_widget.js") ? read("priv/ui/personal_ai_assistant_widget.js") : "";
const s01Js = read("priv/ui/s01_document_card_preview.js");
const s16Js = read("priv/ui/s16_process_graph_panel.js");
const swJs = read("priv/ui/sw.js");
const hist1885Js = exists("priv/historical_1885/imperial_year_1885_panel_v0_2.js")
  ? read("priv/historical_1885/imperial_year_1885_panel_v0_2.js")
  : "";

const ALL_CORE_SOURCES = [
  ["app.html", appHtml],
  ["app_core.js", appCore],
  ["cms_auth_panel.js", cmsAuthJs],
  ["cms_groups_admin_panel.js", cmsGroupsJs],
  ["s01_document_editor_panel.js", s01EditorJs],
  ["personal_ai_assistant_widget.js", personalAiJs],
  ["s01_document_card_preview.js", s01Js],
  ["s16_process_graph_panel.js", s16Js]
].filter(([, src]) => src.length > 0);

const results = [];
function check(id, fn) {
  try {
    fn();
    results.push({ id, ok: true });
  } catch (err) {
    results.push({ id, ok: false, error: String((err && err.message) || err) });
  }
}

const PAYLOADS = [
  "<img src=x onerror=alert(1)>",
  "');alert(1);//",
  '"><script>alert(1)</script>',
  "&lt;&gt;'\""
];

check("WEB-01-legacy-index-removed", () => {
  assert.equal(exists("priv/ui/index.html"), false, "Legacy priv/ui/index.html must be removed");
  assert.equal(appHtml.includes("ROME-HQ"), false, "app.html must not contain legacy ROME-HQ");
});

check("WEB-05-legacy-sync-shim-removed", () => {
  assert.equal(exists("priv/ui/sync_settings_panel.js"), false, "Legacy sync_settings_panel.js must be removed");
  assert.equal(exists("priv/ui/offline_shim.js"), false, "Legacy offline_shim.js must be removed");
});

check("WEB-01-static-no-inline-handlers", () => {
  for (const [name, src] of ALL_CORE_SOURCES) {
    assert.equal(/\son(click|load|error|mouseover)\s*=/i.test(src), false, `${name} must not use inline event handlers`);
    assert.equal(/\beval\s*\(|new\s+Function\s*\(/i.test(src), false, `${name} must not use eval or new Function`);
  }
});

check("WEB-02-static-no-javascript-uri", () => {
  for (const [name, src] of ALL_CORE_SOURCES) {
    assert.equal(/href\s*=\s*["']\s*javascript:/i.test(src), false, `${name} must not contain javascript: href`);
  }
});

check("WEB-03-static-escape-present", () => {
  for (const [name, src] of ALL_CORE_SOURCES.filter(([n]) => n.endsWith(".js"))) {
    assert.ok(src.includes("function escapeHtml("), `${name} must define escapeHtml`);
  }
});

check("WEB-04-static-no-token-logging", () => {
  for (const [name, src] of [...ALL_CORE_SOURCES.filter(([n]) => n.endsWith(".js")), ["sw.js", swJs]]) {
    assert.equal(/console\.(log|info|warn|error)\([^)]*(token|password)/i.test(src), false, `${name} must never log tokens or passwords`);
  }
});

check("WEB-05-static-same-origin-and-sw-api-bypass", () => {
  const authSources = [
    ["app_core.js", appCore],
    ["cms_auth_panel.js", cmsAuthJs],
    ["cms_groups_admin_panel.js", cmsGroupsJs],
    ["s01_document_editor_panel.js", s01EditorJs],
    ["personal_ai_assistant_widget.js", personalAiJs]
  ].filter(([, src]) => src.length > 0);
  for (const [name, src] of authSources) {
    assert.ok(src.includes('credentials: "same-origin"'), `${name} must enforce same-origin credentials`);
  }
  // ADR-011 equivalent coverage: auth channel separation is enforced by types
  // in the canonical Lustre API, not by vanilla-JS string literals.
  const lustreApi = read("packages/ui_lustre/src/frontierdoc_ui/api.gleam");
  for (const token of ["AuthChannel", "Guest", "CookieCsrf", "BearerAgent", "X-CSRF-Token"]) {
    assert.ok(lustreApi.includes(token), `canonical Lustre API lost auth invariant ${token}`);
  }
  const lustreFfi = read("packages/ui_lustre/src/frontierdoc_ui_ffi.mjs");
  assert.ok(lustreFfi.includes("document.cookie"), "canonical Lustre FFI lost CSRF cookie bridge");
  assert.ok(swJs.includes('url.pathname.startsWith("/api/")'), "sw.js must bypass /api/ responses (no secret caching)");
  assert.equal(/https?:\/\//i.test(appHtml), false, "app.html must not load external HTTP/HTTPS resources");
});

check("WEB-06-static-zero-legacy-scripts-in-app", () => {
  for (const legacy of ["first_run_onboarding.js", "layer2_v65_workspace_panel.js", "initiative_v63_panel.js", "app.js"]) {
    assert.equal(appHtml.includes(legacy), false, `app.html must not reference legacy ${legacy}`);
    assert.equal(swJs.includes(legacy), false, `sw.js must not precache legacy ${legacy}`);
  }
});

function loadGlobal(src, filename) {
  const sb = { console, URL, JSON, Date, Object, Array, RegExp, Error, Promise };
  sb.window = sb;
  sb.globalThis = sb;
  vm.runInNewContext(src, sb, { filename });
  return sb;
}

check("WEB-01-behaviour-app-core-escape", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  for (const payload of PAYLOADS.slice(0, 3)) {
    const out = sb.FrontierAppCore.escapeHtml(payload);
    assert.ok(!out.includes("<") && !out.includes(">"), `raw angle bracket leaked: ${out}`);
    assert.ok(!out.includes("'") && !out.includes('"'), `quote breakout leaked: ${out}`);
  }
});

check("WEB-02-behaviour-inbox-xss-neutralized", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  const html = sb.FrontierAppCore.renderInboxItemsHtml([
    { id: "1", from: PAYLOADS[0], subject: PAYLOADS[2], body: PAYLOADS[1] }
  ]);
  assert.equal(/<script|<img/i.test(html), false, `inbox HTML leaked XSS: ${html}`);
});

check("WEB-03-behaviour-stage1-modules-xss-neutralized", () => {
  if (!cmsAuthJs || !cmsGroupsJs || !s01EditorJs || !personalAiJs) {
    // ADR-011 RETIRED: legacy panels removed. Equivalent XSS-safety coverage:
    // Lustre renders through a virtual DOM (0 manual innerHTML in our sources),
    // and Stage 1 CMS/AI ACL invariants stay in the Laplace r2.1 contracts.
    for (const rel of [
      "priv/ui/cms_auth_panel.js", "priv/ui/cms_groups_admin_panel.js",
      "priv/ui/s01_document_editor_panel.js", "priv/ui/personal_ai_assistant_widget.js"
    ]) {
      assert.equal(exists(rel), false, `ADR-011: retired panel still present: ${rel}`);
    }
    const lustreSources = [
      "packages/ui_lustre/src/frontierdoc_ui.gleam",
      "packages/ui_lustre/src/frontierdoc_ui/api.gleam",
      "packages/ui_lustre/src/frontierdoc_ui/types.gleam",
      "packages/ui_lustre/src/frontierdoc_ui_ffi.mjs"
    ];
    for (const rel of lustreSources) {
      const src = read(rel);
      assert.equal(/\.innerHTML\s*[=:]/.test(src), false, `${rel} must not assign innerHTML`);
      assert.equal(/\beval\s*\(/i.test(src), false, `${rel} must not use eval`);
    }
    assert.ok(exists("priv/ui/lustre/frontierdoc_ui.js"), "ADR-011: canonical Lustre bundle missing");
    assert.ok(appHtml.includes('/app/static/lustre/frontierdoc_ui.js'), "ADR-011: /app must load Lustre bundle");
    return;
  }
  const sbAuth = loadGlobal(cmsAuthJs, "cms_auth_panel.js");
  sbAuth.FrontierCmsAuthPanel.resetForTest();
  sbAuth.FrontierCmsAuthPanel.getState().notice = PAYLOADS[0] + PAYLOADS[2];
  assert.equal(/<script|<img/i.test(sbAuth.FrontierCmsAuthPanel.renderPanelHtml()), false, "cms_auth_panel leaked XSS");

  const sbGrp = loadGlobal(cmsGroupsJs, "cms_groups_admin_panel.js");
  sbGrp.FrontierCmsGroupsAdminPanel.resetForTest();
  sbGrp.FrontierCmsGroupsAdminPanel.getState().groups[0].name = PAYLOADS[0] + PAYLOADS[2];
  assert.equal(/<script|<img/i.test(sbGrp.FrontierCmsGroupsAdminPanel.renderPanelHtml()), false, "cms_groups_admin_panel leaked XSS");

  const sbEd = loadGlobal(s01EditorJs, "s01_document_editor_panel.js");
  sbEd.FrontierS01DocumentEditorPanel.resetForTest();
  sbEd.FrontierS01DocumentEditorPanel.getState().doc.title = PAYLOADS[0] + PAYLOADS[2];
  assert.equal(/<script|<img/i.test(sbEd.FrontierS01DocumentEditorPanel.renderPanelHtml()), false, "s01_document_editor_panel leaked XSS");

  const sbAi = loadGlobal(personalAiJs, "personal_ai_assistant_widget.js");
  sbAi.FrontierPersonalAiAssistant.resetForTest();
  sbAi.FrontierPersonalAiAssistant.toggleOpen(true);
  sbAi.FrontierPersonalAiAssistant.getState().messages.push({ sender: "user", text: PAYLOADS[0] + PAYLOADS[2] });
  assert.equal(/<script|<img/i.test(sbAi.FrontierPersonalAiAssistant.renderPanelHtml()), false, "personal_ai_assistant_widget leaked XSS");
});

check("WEB-03-behaviour-s01-xss-neutralized", () => {
  const sb = loadGlobal(s01Js, "s01_document_card_preview.js");
  sb.FrontierS01DocumentCardPreview.resetForTest();
  sb.FrontierS01DocumentCardPreview.getState().doc.title = PAYLOADS[2] + " " + PAYLOADS[0];
  const html = sb.FrontierS01DocumentCardPreview.renderPanelHtml();
  assert.equal(/<script|<img/i.test(html), false, "S-01 card leaked XSS");
});

check("WEB-04-behaviour-s16-xss-neutralized", () => {
  const sb = loadGlobal(s16Js, "s16_process_graph_panel.js");
  sb.FrontierS16ProcessGraphPanel.resetForTest();
  const escaped = sb.FrontierS16ProcessGraphPanel.escapeHtml(PAYLOADS[0] + PAYLOADS[2]);
  assert.equal(/<script|<img/i.test(escaped), false, "S-16 escapeHtml leaked XSS");
});

check("WEB-05-behaviour-bearer-header-normalization", () => {
  const sb = loadGlobal(appCore, "app_core.js");
  const hdrs = sb.FrontierAppCore.buildAuthHeaders("Bearer tok_test_safe", "idem-123");
  assert.equal(hdrs.Authorization, "Bearer tok_test_safe");
  assert.equal(hdrs["X-Idempotency-Key"], "idem-123");
  const noTok = sb.FrontierAppCore.buildAuthHeaders("", "");
  assert.equal(noTok.Authorization, undefined, "empty token must not emit Authorization header");
});

check("WEB-06-behaviour-1885-markdown-xss-safe", () => {
  if (!hist1885Js) return;
  const sb = loadGlobal(hist1885Js, "imperial_year_1885_panel_v0_2.js");
  const out = sb.FrontierImperialYear1885Panel.renderSafeMarkdownBody(
    "# ПСЗРИ №3055\n- **Год:** 1885\n" + PAYLOADS[0] + "\n" + PAYLOADS[2]
  );
  assert.equal(/<script|<img/i.test(out), false, "1885 Markdown renderer leaked XSS");
  assert.ok(out.includes("<strong>Год:</strong>"), "Markdown bold must render safely");
});

check("WEB-06-behaviour-footer-link-text-only", () => {
  assert.ok(appHtml.includes('id="fd-app-footer"'), "app.html must include neutral #fd-app-footer");
  assert.ok(appHtml.includes('id="fd-optional-showcase-slot"'), "app.html must include #fd-optional-showcase-slot");
  assert.ok(appCore.includes("probeOptionalShowcase"), "app_core.js must implement probeOptionalShowcase");
});

console.log("");
for (const item of results) {
  console.log(`${item.ok ? "PASS" : "FAIL"} ${item.id}${item.error ? ` :: ${item.error}` : ""}`);
}
const failed = results.filter((x) => !x.ok).length;
console.log(`FRONTEND_SECURITY_20261210_${failed === 0 ? "PASS" : "FAIL"} total=${results.length} failed=${failed}`);
process.exitCode = failed === 0 ? 0 : 1;
