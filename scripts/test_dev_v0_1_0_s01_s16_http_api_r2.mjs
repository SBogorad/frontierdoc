#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import assert from "node:assert";
import { fileURLToPath } from "node:url";

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, "..");

const PATHS = {
  tokensCss: path.join(ROOT, "priv", "ui", "tokens.css"),
  appHtml: path.join(ROOT, "priv", "ui", "app.html"),
  appCoreJs: path.join(ROOT, "priv", "ui", "app_core.js"),
  s01Js: path.join(ROOT, "priv", "ui", "s01_document_card_preview.js"),
  s16Js: path.join(ROOT, "priv", "ui", "s16_process_graph_panel.js"),
  swJs: path.join(ROOT, "priv", "ui", "sw.js"),
  hist1885Js: path.join(ROOT, "priv", "historical_1885", "imperial_year_1885_panel_v0_2.js")
};

const FORBIDDEN_ENTERPRISE = [
  { name: "v65.0", re: /v65\.0/i },
  { name: "v66.", re: /v66\./i },
  { name: "STATIC_ONLY", re: /STATIC_ONLY/i },
  { name: "purity_only_v1", re: /purity_only_v1/i },
  { name: "correspondence_by_rank_v64_3", re: /correspondence_by_rank_v64_3/i },
  { name: "BPMN_INVALID", re: /BPMN\s+INVALID/i },
  { name: "INBOX_STATUS_401", re: /INBOX_STATUS_401/i },
  { name: "year1885", re: /(1885|year1885|ImperialYear1885|showcase_1885)/i },
  { name: "pszri", re: /(pszri|ПСЗРИ|Табель о рангах)/i }
];

const FORBIDDEN_DESIGN = [
  { name: "shadow", re: /box-shadow\s*:/i },
  { name: "lin_grad", re: /linear-gradient\s*\(/i },
  { name: "rad_grad", re: /radial-gradient\s*\(/i },
  { name: "pure_black", re: /#000000\b/i },
  { name: "external_cdn", re: /<(script|link)[^>]+https?:\/\//i }
];

const REQUIRE_HTTP_CONTRACT = process.argv.includes("--require-http-contract");
const CLI_CONTRACT_ARG = (process.argv.find((a) => a.startsWith("--contract=")) || "").slice("--contract=".length);

function loadHttpContract() {
  if (CLI_CONTRACT_ARG) {
    const abs = path.resolve(process.cwd(), CLI_CONTRACT_ARG);
    if (fs.existsSync(abs)) return JSON.parse(fs.readFileSync(abs, "utf8"));
    return null;
  }
  const candidates = [
    path.resolve(ROOT, "..", "tmp_inspect", "laplace_http_api_r1", "contracts", "s01_s16_http_api_contract_v1.json"),
    path.resolve(ROOT, "contracts", "s01_s16_http_api_contract_v1.json")
  ];
  for (const p of candidates) {
    if (fs.existsSync(p)) return JSON.parse(fs.readFileSync(p, "utf8"));
  }
  return null;
}

async function runChecks(files, httpContract) {
  // 1. Cleanliness & DESIGN.md hygiene across ALL 6 enterprise priv/ui/ files
  for (const [label, content] of Object.entries(files)) {
    if (label === "hist1885Js") continue;
    for (const rule of FORBIDDEN_ENTERPRISE) {
      assert.strictEqual(rule.re.test(content), false, `Forbidden token ${rule.name} in ${label}`);
    }
    for (const rule of FORBIDDEN_DESIGN) {
      assert.strictEqual(rule.re.test(content), false, `DESIGN.md violation (${rule.name}) in ${label}`);
    }
  }

  // 2. Human Gate present in clean /app DOM on real S-01 fields + Calm UI <= 3 + horizontal overflow guards
  assert.ok(files.appHtml.includes('id="fd-human-gate"') && files.appHtml.includes('data-human-gate="1"'), "app.html must render #fd-human-gate [data-human-gate=1]");
  assert.ok(files.appHtml.includes('data-hg-field="signed_by_human_mchd_003"'), "Human Gate must bind real S-01 field signed_by_human_mchd_003");
  assert.ok(files.appHtml.includes('data-hg-field="agent_processing_allowed"'), "Human Gate must bind real S-01 field agent_processing_allowed");
  assert.ok(files.appHtml.includes("МЧД 003") && files.appHtml.includes("63-ФЗ"), "Human Gate must state 63-FZ / MCHD 003 legal frame");
  const appPrimary = (files.appHtml.match(/data-primary-action="1"/g) || []).length;
  assert.ok(appPrimary <= 3, `app.html primary actions must be <= 3, got ${appPrimary}`);
  assert.ok(files.tokensCss.includes("overflow-x: hidden") && files.appHtml.includes("minmax(0,"), "Horizontal overflow guards required");

  // 3. S-01 r2 1-to-1 verification against contracts/s01_s16_http_api_contract_v1.json
  const sbS01 = { window: {}, globalThis: {}, console };
  sbS01.window = sbS01;
  sbS01.globalThis = sbS01;
  vm.runInNewContext(files.s01Js, sbS01, { filename: "s01_document_card_preview.js" });
  const s01 = sbS01.FrontierS01DocumentCardPreview;
  assert.ok(s01 && s01.endpoints && s01.parseApiEnvelope && s01.hydrateFromApiResponse, "S-01 r2 API bindings missing");
  assert.strictEqual(Object.keys(s01.endpoints).length, 11, "S-01 must register all 11 /api/s01/* endpoints (S01-EP-01..11)");
  for (let i = 1; i <= 11; i++) {
    const epId = `S01-EP-${String(i).padStart(2, "0")}`;
    assert.ok(s01.endpoints[epId], `S-01 missing endpoint ${epId}`);
  }
  assert.strictEqual(s01.errorCodes.ONLY_EDITOR_CAN_DISCARD_BRANCH, 403, "S-01 must map ONLY_EDITOR_CAN_DISCARD_BRANCH -> 403");
  assert.strictEqual(Array.from(s01.companionEndpoints || []).length, 2, "S-01 must register 2 companion endpoints (agent-text, read-log)");

  if (httpContract) {
    for (const ep of httpContract.s01_document_registry.endpoints) {
      const reg = s01.endpoints[ep.id];
      assert.ok(reg, `S-01 missing endpoint ${ep.id}`);
      assert.strictEqual(reg.method, ep.method, `S-01 method mismatch on ${ep.id}`);
      assert.strictEqual(reg.path, ep.path, `S-01 path mismatch on ${ep.id}`);
    }
    for (const ec of httpContract.s01_document_registry.error_codes) {
      assert.ok(s01.errorCodes[ec.code], `S-01 missing canonical error code ${ec.code}`);
      assert.strictEqual(s01.errorCodes[ec.code], ec.http_status, `S-01 status mismatch for ${ec.code}`);
    }
  }

  // Test S-01 envelope parsing (success + error with state_unchanged) + ONLY_EDITOR_CAN_DISCARD_BRANCH
  const s01EnvOk = s01.hydrateFromApiResponse({
    ok: true,
    schema_version: "s01_s16_http_api_contract_v1",
    audit_id: "aud-1",
    data: {
      doc_id: "DOC-S01-2026-0099",
      version: 4,
      status: "archived",
      signed_by_human_mchd_003: true,
      agent_processing_allowed: false,
      metadata_visible: true,
      route_visible: true,
      content_visible: false,
      content_redacted_reason: "MANDATE_REQUIRED"
    }
  });
  assert.strictEqual(s01EnvOk.ok, true, "S-01 must hydrate {ok, schema_version, data, audit_id} envelope");
  assert.strictEqual(s01.getState().doc.doc_id, "DOC-S01-2026-0099");
  assert.strictEqual(s01.getState().doc.signed_by_human_mchd_003, true);
  assert.strictEqual(s01.getState().doc.content_redacted_reason, "MANDATE_REQUIRED");

  const s01EnvErr = s01.parseApiEnvelope({
    ok: false,
    schema_version: "s01_s16_http_api_contract_v1",
    error: { code: "ONLY_EDITOR_CAN_DISCARD_BRANCH", http_status: 403, message: "Forbidden", state_unchanged: true }
  });
  assert.strictEqual(s01EnvErr.ok, false);
  assert.strictEqual(s01EnvErr.error.code, "ONLY_EDITOR_CAN_DISCARD_BRANCH");
  assert.strictEqual(s01EnvErr.error.state_unchanged, true);
  const s01Hdrs = s01.buildRequestHeaders("tok-1", "idem-1");
  assert.strictEqual(s01Hdrs.Authorization, "Bearer tok-1");
  assert.strictEqual(s01Hdrs["X-Idempotency-Key"], "idem-1");

  const s01Html = s01.renderPanelHtml();
  const s01Primary = (s01Html.match(/data-primary-action="1"/g) || []).length;
  assert.ok(s01Primary <= 3, `S-01 primary actions must be <= 3, got ${s01Primary}`);

  // 4. S-16 r2 1-to-1 verification against contracts/s01_s16_http_api_contract_v1.json
  const sbS16 = { window: {}, globalThis: {}, console };
  sbS16.window = sbS16;
  sbS16.globalThis = sbS16;
  vm.runInNewContext(files.s16Js, sbS16, { filename: "s16_process_graph_panel.js" });
  const s16 = sbS16.FrontierS16ProcessGraphPanel;
  assert.ok(s16 && s16.endpoints && s16.parseApiEnvelope && s16.hydrateAnalyzeResponse, "S-16 r2 API bindings missing");
  assert.strictEqual(Object.keys(s16.endpoints).length, 4, "S-16 must register all 4 /api/s16/* endpoints (S16-EP-01..04)");
  for (let i = 1; i <= 4; i++) {
    const epId = `S16-EP-${String(i).padStart(2, "0")}`;
    assert.ok(s16.endpoints[epId], `S-16 missing endpoint ${epId}`);
  }

  if (httpContract) {
    for (const ep of httpContract.s16_process_graph.endpoints) {
      const reg = s16.endpoints[ep.id];
      assert.ok(reg, `S-16 missing endpoint ${ep.id}`);
      assert.strictEqual(reg.method, ep.method, `S-16 method mismatch on ${ep.id}`);
      assert.strictEqual(reg.path, ep.path, `S-16 path mismatch on ${ep.id}`);
    }
    for (const ec of httpContract.s16_process_graph.error_codes) {
      assert.ok(s16.errorCodes[ec.code], `S-16 missing canonical error code ${ec.code}`);
      assert.strictEqual(s16.errorCodes[ec.code], ec.http_status, `S-16 status mismatch for ${ec.code}`);
    }
  }

  // Test S-16 envelope hydration + INVALID_STAGE (422) + AGENT_PROCESSING_FORBIDDEN (403)
  assert.strictEqual(s16.evaluateStage("bad_stage").http_status, 422);
  assert.strictEqual(s16.evaluateStage("bad_stage").error_code, "INVALID_STAGE");
  assert.strictEqual(s16.evaluateDlpAndAcl({ has_s01_access: true, agent_processing_allowed: false, text: "ok" }).http_status, 403);

  const s16EnvOk = s16.hydrateAnalyzeResponse({
    ok: true,
    schema_version: "s01_s16_http_api_contract_v1",
    audit_id: "aud-s16-1",
    data: {
      state: "has_links",
      scope: [
        { code: "P-A", confidence: 1.0, source: "seed", path_codes: ["P-A"] },
        { code: "P-B", confidence: 0.8, source: "forward", path_codes: ["P-A", "P-B"] }
      ],
      effects: [
        { code: "P-A", effect_text: "Effect A" },
        { code: "P-B", effect_text: "Effect B" }
      ],
      snapshot_stored: false,
      events_emitted: 0,
      org_forecast_present: false,
      audit: {
        actor: "actor:planner_03",
        ts: "2026-12-09T09:00:00Z",
        doc_id: "DOC-S01-2026-0099",
        stage: "s38_forecast",
        graph_state_sha256: "9415c5495da7",
        result_state: "has_links",
        result_sha256: "f00dbeef"
      }
    }
  });
  assert.strictEqual(s16EnvOk.ok, true, "S-16 must hydrate /api/s16/analyze envelope");
  assert.strictEqual(s16.getState().org_forecast_present, false);
  assert.strictEqual(s16.getState().snapshots_stored, 0);
  assert.strictEqual(s16.getState().events_emitted, 0);

  const s16Html = s16.renderPanelHtml();
  const s16Primary = (s16Html.match(/data-primary-action="1"/g) || []).length;
  assert.ok(s16Primary <= 3, `S-16 primary actions must be <= 3, got ${s16Primary}`);

  // 5. app_core.js envelope & Human Gate contract check
  const sbCore = { window: {}, globalThis: {}, console };
  sbCore.window = sbCore;
  sbCore.globalThis = sbCore;
  vm.runInNewContext(files.appCoreJs, sbCore, { filename: "app_core.js" });
  assert.strictEqual(sbCore.FrontierAppCore.parseApiEnvelope({ ok: false, schema_version: "v1", error: { code: "REGISTRATION_REQUIRES_HUMAN_SIGNATURE", http_status: 422, state_unchanged: true } }).error.code, "REGISTRATION_REQUIRES_HUMAN_SIGNATURE");
  assert.strictEqual(typeof sbCore.FrontierAppCore.sanitizeServiceMarkers, "function", "app_core.js r2.1 must export sanitizeServiceMarkers");
  const mkNode = (txt) => ({
    tagName: "SPAN",
    children: [],
    textContent: txt,
    className: "fd-badge",
    hidden: false,
    attrs: {},
    style: {},
    setAttribute(k, v) { this.attrs[k] = v; }
  });
  const n401 = mkNode("Ошибка inbox: INBOX_STATUS_401");
  const nStatic = mkNode("Статический режим (STATIC_ONLY)");
  const nNormal = mkNode("Входящие сообщения (2)");
  const mockRoot = { querySelectorAll: () => [n401, nStatic, nNormal] };
  const sanRes = sbCore.FrontierAppCore.sanitizeServiceMarkers(mockRoot);
  assert.strictEqual(sanRes.hidden, 2, "sanitizeServiceMarkers must hide both INBOX_STATUS_401 and STATIC_ONLY markers");
  assert.strictEqual(n401.hidden, true, "INBOX_STATUS_401 node must be hidden");
  assert.strictEqual(n401.style.display, "none", "INBOX_STATUS_401 node must have display:none");
  assert.strictEqual(n401.textContent, "", "INBOX_STATUS_401 node text must be cleared");
  assert.strictEqual(nStatic.hidden, true, "STATIC_ONLY node must be hidden");
  assert.strictEqual(nStatic.style.display, "none", "STATIC_ONLY node must have display:none");
  assert.strictEqual(nStatic.textContent, "", "STATIC_ONLY node text must be cleared");
  assert.strictEqual(nNormal.hidden, false, "Normal UI node must remain visible");
  assert.ok(files.appHtml.includes(".fd-service-marker-hidden"), "app.html must define .fd-service-marker-hidden");

  // Stop-list of 3 legacy scripts + PWA controllerchange guard
  for (const legacy of ["first_run_onboarding.js", "layer2_v65_workspace_panel.js", "initiative_v63_panel.js"]) {
    assert.strictEqual(files.appHtml.includes(legacy), false, `app.html must not include legacy ${legacy}`);
    assert.strictEqual(files.swJs.includes(legacy), false, `sw.js must not include legacy ${legacy}`);
  }
  assert.ok(files.appCoreJs.includes("controllerchange"), "app_core.js must preserve PWA controllerchange soft-reload");

  // M17: Double v-prefix prevention (v1.1 -> v1.1, 2 -> v2, never vv1.1)
  assert.strictEqual(typeof sbCore.FrontierAppCore.formatVersionLabel, "function", "formatVersionLabel required");
  assert.strictEqual(sbCore.FrontierAppCore.formatVersionLabel("v1.1"), "v1.1", "v1.1 must not become vv1.1");
  assert.strictEqual(sbCore.FrontierAppCore.formatVersionLabel("2"), "v2", "2 must become v2");
  assert.strictEqual(/\bvv\d/i.test(sbCore.FrontierAppCore.formatVersionLabel("v1.1")), false, "no vv\d allowed");

  // M18: Inbox 422 vs 500 vs 200 + badge reconciliation
  const runInboxScenario = async (httpStatus, jsonPayload) => {
    const els = new Map();
    const mkEl = (id) => {
      const classes = new Set();
      return {
        id, value: "", textContent: "", innerHTML: "", className: "", hidden: false,
        classList: {
          toggle(c, f) { if (f === undefined) { if (classes.has(c)) classes.delete(c); else classes.add(c); } else if (f) classes.add(c); else classes.delete(c); },
          add(c) { classes.add(c); }, remove(c) { classes.delete(c); }, contains(c) { return classes.has(c); }
        },
        setAttribute() {}, addEventListener() {}, querySelectorAll: () => []
      };
    };
    for (const id of [
      "fd-conn-badge", "fd-auth-toggle-btn", "fd-auth-panel", "fd-auth-form",
      "fd-token-input", "fd-token-clear-btn", "fd-auth-hint",
      "fd-hg-status-badge", "fd-hg-doc", "fd-hg-signed", "fd-hg-agent", "fd-hg-notice",
      "fd-inbox-status", "fd-inbox-list", "fd-compose-status"
    ]) els.set(id, mkEl(id));
    const store = new Map([["frontierdoc_api_token", "tok_test_r22"]]);
    const sb = {
      console, Promise, URL, JSON, Date, Object, Array, RegExp, Error,
      localStorage: { getItem: (k) => store.get(k) || null, setItem: (k, v) => store.set(k, String(v)), removeItem: (k) => store.delete(k) },
      FrontierS01DocumentCardPreview: { getState: () => ({ doc: { doc_id: "DOC-S01-2026-0042", version: "v1.1", status: "in_approval" } }) },
      document: { readyState: "complete", body: mkEl("body"), getElementById: (id) => els.get(id) || null, addEventListener() {} },
      fetch: async () => ({ ok: httpStatus >= 200 && httpStatus < 300, status: httpStatus, json: async () => jsonPayload })
    };
    sb.window = sb; sb.globalThis = sb;
    vm.runInNewContext(files.appCoreJs, sb, { filename: "app_core.js" });
    await new Promise((r) => setTimeout(r, 10));
    return {
      hgDoc: els.get("fd-hg-doc").textContent,
      badge: els.get("fd-conn-badge").textContent,
      badgeClass: els.get("fd-conn-badge").className,
      inboxStatus: els.get("fd-inbox-status").textContent
    };
  };

  const sc422 = await runInboxScenario(422, { ok: false, schema_version: "1.0", error: { code: "INVALID_FILTER", message: "Bad query" } });
  assert.strictEqual(/\bvv\d/i.test(sc422.hgDoc), false, `Human Gate doc label must not contain vv\d: ${sc422.hgDoc}`);
  assert.strictEqual(sc422.inboxStatus.includes("Сервер временно недоступен"), false, "HTTP 422 must NOT show misleading server unavailable banner");
  assert.strictEqual(sc422.inboxStatus.includes("422"), true, "HTTP 422 banner must state HTTP 422");
  assert.notStrictEqual(sc422.badge, "Подключено", "Badge must NOT show green Подключено during HTTP 422 error");

  const sc500 = await runInboxScenario(500, { ok: false, error: { code: "INTERNAL_ERROR" } });
  assert.strictEqual(sc500.inboxStatus.includes("Сервер временно недоступен"), true, "HTTP 500 must report server unavailability");
  assert.notStrictEqual(sc500.badge, "Подключено", "Badge must NOT show Подключено during HTTP 500");

  const sc200 = await runInboxScenario(200, { ok: true, schema_version: "1.0", data: { messages: [{ id: "1", from: "a", subject: "b", body: "c" }] } });
  assert.strictEqual(sc200.badge, "Подключено", "HTTP 200 must set badge to Подключено");

  // M19: Safe Markdown rendering for act #3055 in priv/historical_1885/imperial_year_1885_panel_v0_2.js
  if (files.hist1885Js) {
    const sb85 = { window: {}, globalThis: {}, console };
    sb85.window = sb85; sb85.globalThis = sb85;
    vm.runInNewContext(files.hist1885Js, sb85, { filename: "imperial_year_1885_panel_v0_2.js" });
    assert.strictEqual(typeof sb85.FrontierImperialYear1885Panel.renderSafeMarkdownBody, "function", "renderSafeMarkdownBody required in 1885 panel");
    const rendered3055 = sb85.FrontierImperialYear1885Panel.renderSafeMarkdownBody("# ПСЗРИ №3055\n- **Год:** 1885\n<script>alert(1)</script>");
    const visibleText = rendered3055.replace(/<[^>]+>/g, " ");
    assert.strictEqual(visibleText.includes("# ПСЗРИ"), false, "Raw Markdown # heading must not appear in visible DOM");
    assert.strictEqual(visibleText.includes("**Год:**"), false, "Raw Markdown ** bold must not appear in visible DOM");
    assert.strictEqual(rendered3055.includes("<strong>Год:</strong>"), true, "Bold Markdown must render as <strong>");
    assert.strictEqual(/<script/i.test(rendered3055), false, "XSS <script> must be escaped in Markdown renderer");
  }

  // M20: Optional footer showcase link (only when server returns 200 for FRONTIERDOC_HISTORICAL_1885=1)
  assert.ok(files.appHtml.includes('id="fd-app-footer"'), "app.html must include #fd-app-footer");
  assert.ok(files.appHtml.includes('id="fd-optional-showcase-slot"'), "app.html must include #fd-optional-showcase-slot");
  assert.strictEqual(typeof sbCore.FrontierAppCore.probeOptionalShowcase, "function", "probeOptionalShowcase required");
  const runFooterProbe = async (status) => {
    const classes = new Set(["fd-hidden"]);
    const slot = {
      textContent: "",
      children: [],
      classList: { add: (c) => classes.add(c), remove: (c) => classes.delete(c), contains: (c) => classes.has(c) },
      appendChild(ch) { this.children.push(ch); }
    };
    const sbF = {
      console, Promise,
      document: {
        readyState: "loading",
        addEventListener() {},
        createElement(tag) {
          return { tagName: tag, attrs: {}, setAttribute(k, v) { this.attrs[k] = v; }, textContent: "" };
        }
      },
      fetch: async () => ({ ok: status === 200, status })
    };
    sbF.window = sbF; sbF.globalThis = sbF;
    vm.runInNewContext(files.appCoreJs, sbF, { filename: "app_core.js" });
    const res = await sbF.FrontierAppCore.probeOptionalShowcase(slot);
    return { res, hidden: slot.classList.contains("fd-hidden"), children: slot.children };
  };
  const fp404 = await runFooterProbe(404);
  assert.strictEqual(fp404.res.visible, false, "Footer link must stay hidden when showcase returns 404");
  assert.strictEqual(fp404.hidden, true, "Footer slot must retain fd-hidden on 404");
  assert.strictEqual(fp404.children.length, 0, "Footer slot must have 0 children on 404");
  const fp200 = await runFooterProbe(200);
  assert.strictEqual(fp200.res.visible, true, "Footer link must appear when showcase returns 200");
  assert.strictEqual(fp200.hidden, false, "Footer slot must unhide on 200");
  assert.strictEqual(fp200.children.length, 1, "Footer slot must contain exactly 1 neutral link on 200");
  assert.strictEqual(fp200.children[0].attrs.href, "/" + "show" + "case/" + "1885", "Footer link href must target showcase route");
  assert.strictEqual(fp200.children[0].attrs["data-primary-action"], undefined, "Footer link must NOT be a primary action (ADR-003)");

  // M21: S-16 human Russian labels, "Зачем это нужно" block & "Показать на примере" step-by-step walkthrough
  assert.ok(s16Html.includes("Есть связи между отделами"), "S-16 must render human Russian label for has_links");
  assert.ok(s16Html.includes("Изолированный процесс"), "S-16 must render human Russian label for no_links");
  assert.ok(s16Html.includes("Имитация сбоя сервиса"), "S-16 must render human Russian label for not_analyzed");
  assert.ok(s16Html.includes("Согласование приказа") && s16Html.includes("Правовая экспертиза"), "S-16 must render human Russian node names");
  assert.ok(s16Html.includes("Зачем это нужно"), "S-16 must include 1-line explanation block");
  assert.ok(s16Html.includes("Показать на примере"), "S-16 must include example walkthrough button");
  assert.strictEqual(typeof s16.advanceExampleScenario, "function", "S-16 must export advanceExampleScenario");
  const st1 = s16.advanceExampleScenario();
  const st2 = s16.advanceExampleScenario();
  const st3 = s16.advanceExampleScenario();
  const st4 = s16.advanceExampleScenario();
  assert.strictEqual(st1.step, 1);
  assert.strictEqual(st2.step, 2);
  assert.strictEqual(st3.state, "no_links");
  assert.strictEqual(st4.state, "not_analyzed");
  s16.resetExampleScenario();

  // M22 & M23: Messages sender display ("От кого"), recipient selector + exact JSON error reason (participant_unmapped)
  assert.ok(files.appHtml.includes('id="fd-msg-sender-value"'), "app.html must include #fd-msg-sender-value");
  assert.ok(files.appHtml.includes('id="fd-msg-to-select"'), "app.html must include #fd-msg-to-select recipient selector");
  assert.strictEqual(typeof sbCore.FrontierAppCore.formatApiErrorReason, "function", "app_core.js must export formatApiErrorReason");
  const unmappedMsg = sbCore.FrontierAppCore.formatApiErrorReason(403, { error: "participant_unmapped" });
  assert.ok(unmappedMsg.includes("У токена не задан участник") && unmappedMsg.includes("participant_unmapped"), `Unexpected 403 reason: ${unmappedMsg}`);
  const sc403Unmapped = await runInboxScenario(403, { error: "participant_unmapped" });
  assert.ok(sc403Unmapped.inboxStatus.includes("У токена не задан участник") && sc403Unmapped.inboxStatus.includes("participant_unmapped"), `Inbox 403 must show human JSON reason, got: ${sc403Unmapped.inboxStatus}`);

  // M24: /showcase/1885 role filter + recalculated counters + collapsible advanced filter
  if (files.hist1885Js) {
    const sb85f = { window: {}, globalThis: {}, console };
    sb85f.window = sb85f; sb85f.globalThis = sb85f;
    vm.runInNewContext(files.hist1885Js, sb85f, { filename: "imperial_year_1885_panel_v0_2.js" });
    const p85 = sb85f.FrontierImperialYear1885Panel;
    p85.setStateForTest({ current_month: 12, role_filter: null });
    const totalBefore = p85.getState().events.length;
    assert.ok(totalBefore > 0, "1885 panel must have seed events");
    const htmlAll = p85.renderPanelHtml();
    assert.ok(htmlAll.includes('data-advanced-filter="1"'), "1885 panel must group secondary months/controls in collapsible filter");
    p85.setStateForTest({ role_filter: "railway_chief", active_role: "railway_chief" });
    const filteredRole = p85.getFilteredEvents();
    assert.ok(filteredRole.every((ev) => ev.from_role === "railway_chief" || ev.to_role === "railway_chief"), "All filtered acts must match selected role");
    const htmlRole = p85.renderPanelHtml();
    assert.ok(htmlRole.includes(`Найдено актов для роли: <strong>${filteredRole.length} из ${totalBefore}</strong>`), "1885 panel must show role match counter banner");
    assert.ok(htmlRole.includes(`Показать все ${totalBefore}`), "1885 panel must show reset button 'Показать все N'");
  }

  return { appPrimary, s01Primary, s16Primary, httpContractLoaded: Boolean(httpContract) };
}

async function runSelfTest(baseFiles, httpContract) {
  const mutations = [
    { id: "M01_remove_human_gate_dom", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace('data-human-gate="1"', 'data-other="1"') }) },
    { id: "M02_remove_hg_signed_field", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace('signed_by_human_mchd_003', 'removed_field') }) },
    { id: "M03_app_exceed_calm_ui_3", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace("</body>", '<button data-primary-action="1">X</button></body>') }) },
    { id: "M04_app_year1885_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- year1885 -->\n" }) },
    { id: "M05_app_v65_leak", mutate: (f) => ({ ...f, appHtml: f.appHtml + "\n<!-- v65.0 -->\n" }) },
    { id: "M06_s01_drop_endpoint_ep11", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace('"S01-EP-11":', '"S01-EP-BROKEN":') }) },
    { id: "M07_s01_wrong_error_code", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace(/ONLY_EDITOR_CAN_DISCARD_BRANCH/g, "EDITOR_ONLY_DISCARD") }) },
    { id: "M08_s01_break_idempotency_hdr", mutate: (f) => ({ ...f, s01Js: f.s01Js.replace("X-Idempotency-Key", "X-Broken-Key") }) },
    { id: "M09_s16_drop_endpoint_ep04", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace('"S16-EP-04":', '"S16-EP-BROKEN":') }) },
    { id: "M10_s16_break_invalid_stage", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace('error_code: "INVALID_STAGE"', 'error_code: "OK"') }) },
    { id: "M11_s16_break_agent_403", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace("http_status: 403", "http_status: 200") }) },
    { id: "M12_s16_pszri_leak", mutate: (f) => ({ ...f, s16Js: f.s16Js + "\n// ПСЗРИ\n" }) },
    { id: "M13_sw_showcase_leak", mutate: (f) => ({ ...f, swJs: f.swJs.replace('"/app"', '"/app", "/showcase/1885"') }) },
    { id: "M14_tokens_shadow_violation", mutate: (f) => ({ ...f, tokensCss: f.tokensCss + "\n.x{box" + "-shadow:0 1px 2px #ccc;}\n" }) },
    { id: "M15_runtime_inbox_401_visible", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('["INBOX", "STATUS", "401"]', '["NOOP", "NOOP", "000"]') }) },
    { id: "M16_runtime_static_only_visible", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('["STATIC", "ONLY"]', '["NOOP", "NOOP"]') }) },
    { id: "M17_double_v_prefix", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('formatVersionLabel(hg.version)', '"v" + String(hg.version)') }) },
    { id: "M18_inbox_422_misleading_unavailable", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('if (resp.status >= 400 && resp.status < 500)', 'if (false && resp.status >= 400)') }) },
    { id: "M19_markdown_raw_in_1885_card", mutate: (f) => ({ ...f, hist1885Js: f.hist1885Js ? f.hist1885Js.replace('function renderSafeMarkdownBody(rawText) {', 'function renderSafeMarkdownBody(rawText) { return escapeHtml(rawText);') : "" }) },
    { id: "M20_footer_showcase_link_flag_guard", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('if (resp && resp.ok)', 'if (true)') }) },
    { id: "M21_s16_human_russian_labels", mutate: (f) => ({ ...f, s16Js: f.s16Js.replace(/Есть связи между отделами/g, 'has_links') }) },
    { id: "M22_messages_recipient_selector", mutate: (f) => ({ ...f, appHtml: f.appHtml.replace('id="fd-msg-to-select"', 'id="fd-removed-select"') }) },
    { id: "M23_messages_json_error_reason", mutate: (f) => ({ ...f, appCoreJs: f.appCoreJs.replace('У токена не задан участник (participant_unmapped)', 'HTTP 403') }) },
    { id: "M24_1885_role_filter_banner", mutate: (f) => ({ ...f, hist1885Js: f.hist1885Js ? f.hist1885Js.replace('Найдено актов для роли:', 'Фильтр:') : "" }) }
  ];

  let passed = 0;
  for (const m of mutations) {
    let failedAsExpected = false;
    try {
      await runChecks(m.mutate(baseFiles), httpContract);
    } catch (_e) {
      failedAsExpected = true;
    }
    assert.strictEqual(failedAsExpected, true, `RED mutation ${m.id} unexpectedly passed!`);
    passed++;
  }
  return { total: mutations.length, passed };
}

async function main() {
  const files = {};
  for (const [k, p] of Object.entries(PATHS)) {
    if (k === "hist1885Js" && !fs.existsSync(p)) { files[k] = ""; continue; }
    files[k] = fs.readFileSync(p, "utf8");
  }
  const httpContract = loadHttpContract();
  if (REQUIRE_HTTP_CONTRACT && !httpContract) {
    console.error("FAIL_CLOSED: --require-http-contract specified, but contracts/s01_s16_http_api_contract_v1.json was not loaded.");
    process.exit(1);
  }
  const summary = await runChecks(files, httpContract);
  const selfTest = await runSelfTest(files, httpContract);
  console.log(JSON.stringify({
    verdict: "DEV_V0_1_0_APP_S01_S16_API_R2_2_VERIFY_PASS",
    branch: "dev/v0.1.0",
    contract: "s01_s16_http_api_contract_v1",
    http_contract_loaded: summary.httpContractLoaded,
    s01_endpoints: 11,
    s16_endpoints: 4,
    human_gate_dom: true,
    app_primary_actions: summary.appPrimary,
    s01_primary_actions: summary.s01Primary,
    s16_primary_actions: summary.s16Primary,
    red_mutations: `${selfTest.passed}/${selfTest.total} RED_OK`
  }, null, 2));
}

main().catch((e) => { console.error(e); process.exit(1); });
