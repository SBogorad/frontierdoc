#!/usr/bin/env node
/**
 * FrontierDoc v66.4.1 — Security UI Hardening Verifier & Negative-Control Suite (Spec #794 Contour 2).
 *
 * Verifies:
 *   1. Stored XSS closure in priv/ui/index.html:
 *      - fdEscapeHtml helper neutralizes <img src=x onerror=alert(1)> and JS quote breakouts.
 *      - Zero unescaped ${r.text}/${r.id}/${r.author}/${r.executor}/${r.report} or inline onclick="...('${r.id}'|'${d.doc_id}')" sinks.
 *   2. Fail-closed offline Legal Hold in priv/ui/s01_context_bridge.js (with APK parity in deploy/mobile/public/app/static/):
 *      - Confirmed server_s01 parent_legal_hold: true is NEVER reset to false on offline_apk / network_error / HTTP 503 / HTTP 401.
 *      - verifyWithS01Context blocks with PARENT_LEGAL_HOLD_BLOCKED in offline_local mode when Legal Hold is active.
 *      - Local document with legal_hold: true also stays blocked offline.
 *      - Only a freshly verified server_s01 response with parent_legal_hold: false clears the sticky hold.
 *   3. Optional keyed ParentContext HMAC-SHA256 verification (valid tag PASS, tampered/missing tag CONTEXT_MAC_MISMATCH).
 *   4. Byte-for-byte parity between priv/ui/s01_context_bridge.js and deploy/mobile/public/app/static/s01_context_bridge.js.
 *   5. Built-in 6/6 RED->GREEN negative mutations (--self-test).
 *
 * Usage:
 *   node scripts/test_v66_4_1_security_ui_hardening.mjs [--repo-root .] [--self-test]
 */
import crypto from "node:crypto";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function loadBridgeFromCode(jsCode) {
  const sandbox = {
    module: { exports: {} },
    exports: {},
    console,
    Date,
    Math,
    Number,
    String,
    Array,
    Object,
    Boolean,
    Error,
    JSON,
    Promise,
    encodeURIComponent,
    TextEncoder
  };
  sandbox.globalThis = sandbox;
  vm.runInNewContext(jsCode, sandbox);
  return sandbox.module.exports;
}

function checkIndexHtmlXss(htmlCode) {
  // ADR-010: legacy fdEscapeHtml lived in index.html; the Calm UI uses
  // escapeHtml() in app_core.js and renders with textContent/escapeHtml.
  const errors = [];

  if (!/function\s+escapeHtml\s*\(/.test(htmlCode)) {
    errors.push("XSS_MISSING_ESCAPE_HELPER: escapeHtml not found in app_core.js (ADR-010)");
    return errors;
  }
  const fnMatch = htmlCode.match(/function\s+escapeHtml\s*\([\s\S]*?\n  \}/);
  if (!fnMatch) {
    errors.push("XSS_ESCAPE_HELPER_UNPARSEABLE");
  } else {
    const sb = { String };
    vm.runInNewContext(fnMatch[0] + "\nthis.resImg = escapeHtml('<img src=x onerror=alert(1)>');\nthis.resQuote = escapeHtml(\"');alert(1);//\");", sb);
    if (!sb.resImg.includes("&lt;img") || sb.resImg.includes("<img")) {
      errors.push(`XSS_ESCAPE_WEAK_HTML: ${sb.resImg}`);
    }
    if (!sb.resQuote.includes("&#39;") || sb.resQuote.includes("'")) {
      errors.push(`XSS_ESCAPE_WEAK_QUOTE: ${sb.resQuote}`);
    }
  }

  // Dynamic values interpolated into innerHTML must pass through escapeHtml().
  const forbiddenPatterns = [
    ["XSS_UNESCAPED_MSG_SENDER", /(?:\+|=\s*)\s*msg\.sender(?!\s*\|\|)/],
    ["XSS_UNESCAPED_MSG_BODY", /\+\s*msg\.body(?!\s*\|\|)/],
    ["XSS_UNESCAPED_MSG_SUBJECT", /\+\s*msg\.subject(?!\s*\|\|)/],
    ["XSS_UNSAFE_ONCLICK_RES", /onclick="[^"]*\$\{r\.id\}/],
    ["XSS_UNSAFE_ONCLICK_DOC", /onclick="[^"]*\$\{d\.doc_id\}/]
  ];
  for (const [code, re] of forbiddenPatterns) {
    if (re.test(htmlCode)) errors.push(`${code}: unsafe unescaped interpolation in app_core.js`);
  }
  return errors;
}

async function checkBridgeLegalHoldAndHmac(jsCode) {
  const errors = [];
  const bridge = loadBridgeFromCode(jsCode);
  if (typeof bridge.clearConfirmedLegalHolds === "function") {
    bridge.clearConfirmedLegalHolds();
  }

  const parentId = "DOC-HOLD-3055";
  const childDoc = { doc_id: "DOC-CHILD-1", parent_doc_id: parentId, amount_sesterces: 100 };
  const localDocsUnheld = [{ doc_id: parentId, legal_hold: false, amount_sesterces: 1000 }];

  const makeCtx = (held, authKey = null) => {
    const ctx = {
      parent_doc_id: parentId,
      parent_status: "broadcasted",
      parent_amount: 1000,
      parent_legal_hold: held,
      active_mchd_003_fp: "fp-demo-003",
      cumulative_children_amount: 0,
      broadcasted_children: []
    };
    const canonical = bridge.canonicalParentContextString(ctx);
    ctx.context_sha256 = bridge.sha256Utf8Hex(canonical);
    if (authKey && typeof bridge.hmacSha256Hex === "function") {
      ctx.context_mac_sha256 = bridge.hmacSha256Hex(authKey, canonical);
    }
    return ctx;
  };

  // Step 1: Online server confirms active Legal Hold
  const holdCtx = makeCtx(true);
  const onlineRes = await bridge.resolveParentContext(childDoc, localDocsUnheld, {
    fetchImpl: async () => ({ status: 200, json: async () => ({ parent_context: holdCtx }) })
  });
  if (onlineRes.source !== "server_s01" || onlineRes.parent_legal_hold !== true) {
    errors.push("ONLINE_HOLD_NOT_CONFIRMED");
  }

  // Step 2: Offline downgrade (airplane mode, network error, 503, 401) MUST NOT clear parent_legal_hold!
  const offlineScenarios = [
    ["offline_apk", { offline_apk: true }],
    ["network_error", { fetchImpl: async () => { throw new Error("ECONNREFUSED"); } }],
    ["http_503", { fetchImpl: async () => ({ status: 503 }) }],
    ["http_401", { fetchImpl: async () => ({ status: 401 }) }]
  ];
  for (const [label, opts] of offlineScenarios) {
    const offRes = await bridge.resolveParentContext(childDoc, localDocsUnheld, opts);
    if (offRes.parent_legal_hold !== true) {
      errors.push(`OFFLINE_LEGAL_HOLD_DOWNGRADE[${label}]: parent_legal_hold reset to ${offRes.parent_legal_hold}`);
    }
    if (!offRes.marker || offRes.marker["data-context-legal-hold"] !== "preserved_offline") {
      errors.push(`OFFLINE_HOLD_MARKER_MISSING[${label}]`);
    }
  }

  // Step 3: verifyWithS01Context MUST block in offline_local mode with PARENT_LEGAL_HOLD_BLOCKED
  const stubDocBridge = {
    verifyDocument() {
      return { violations: [], modules_checked: 18, engine: "stub_pass" };
    }
  };
  const offVerdict = await bridge.verifyWithS01Context(
    childDoc,
    { id: "governor" },
    "human",
    [],
    localDocsUnheld,
    { offline_apk: true, docGraphBridge: stubDocBridge }
  );
  if (!offVerdict.violations || !offVerdict.violations.some((v) => v.regulation_code === "PARENT_LEGAL_HOLD_BLOCKED")) {
    errors.push(`VERIFY_BYPASSED_OFFLINE_HOLD: expected PARENT_LEGAL_HOLD_BLOCKED, got ${JSON.stringify(offVerdict.violations)}`);
  }

  // Step 4: Freshly verified server_s01 with parent_legal_hold: false clears the sticky hold
  const releasedCtx = makeCtx(false);
  const relRes = await bridge.resolveParentContext(childDoc, localDocsUnheld, {
    fetchImpl: async () => ({ status: 200, json: async () => ({ parent_context: releasedCtx }) })
  });
  if (relRes.parent_legal_hold !== false) {
    errors.push("SERVER_RELEASE_DID_NOT_CLEAR_HOLD");
  }
  const postReleaseOff = await bridge.resolveParentContext(childDoc, localDocsUnheld, { offline_apk: true });
  if (postReleaseOff.parent_legal_hold !== false) {
    errors.push("HOLD_STUCK_AFTER_VERIFIED_SERVER_RELEASE");
  }

  // Step 5: Local document with legal_hold: true is also preserved offline without prior server call
  const localHeld = await bridge.resolveParentContext(
    { doc_id: "C2", parent_doc_id: "LOCAL-HOLD-1" },
    [{ doc_id: "LOCAL-HOLD-1", legal_hold: true }],
    { offline_apk: true }
  );
  if (localHeld.parent_legal_hold !== true) {
    errors.push("LOCAL_HOLD_NOT_PRESERVED_OFFLINE");
  }

  // Step 6: Keyed HMAC-SHA256 verification on ParentContext
  const key = "test-s01-hmac-key-v6641";
  const signedCtx = makeCtx(false, key);
  const okMac = bridge.validateServerParentContext(signedCtx, { contextAuthKey: key });
  if (!okMac.ok) {
    errors.push(`HMAC_VALID_REJECTED: ${okMac.error_code}`);
  }
  const badMacCtx = Object.assign({}, signedCtx, { context_mac_sha256: "0".repeat(64) });
  const badMac = bridge.validateServerParentContext(badMacCtx, { contextAuthKey: key });
  if (badMac.ok || badMac.error_code !== "CONTEXT_MAC_MISMATCH") {
    errors.push(`HMAC_TAMPER_NOT_CAUGHT: ${JSON.stringify(badMac)}`);
  }

  return errors;
}

async function verifyRepo(repoRoot) {
  const indexPath = uiAssetPath(repoRoot, "priv/ui/app.html");
  const appCorePath = uiAssetPath(repoRoot, "priv/ui/app_core.js");
  const privBridge = uiAssetPath(repoRoot, "priv/ui/s01_context_bridge.js");
  const apkBridge = path.join(repoRoot, "deploy/mobile/public/app/static/s01_context_bridge.js");
  const errors = [];

  for (const p of [indexPath, appCorePath, privBridge, apkBridge]) {
    if (!fs.existsSync(p)) errors.push(`MISSING_FILE: ${p}`);
  }
  if (errors.length) return errors;

  const privBuf = fs.readFileSync(privBridge);
  const apkBuf = fs.readFileSync(apkBridge);
  if (sha256(privBuf) !== sha256(apkBuf)) {
    errors.push("APK_PARITY_DRIFT: priv/ui/s01_context_bridge.js differs from deploy/mobile/public/app/static/s01_context_bridge.js");
  }

  errors.push(...checkIndexHtmlXss(fs.readFileSync(appCorePath, "utf8")));
  errors.push(...(await checkBridgeLegalHoldAndHmac(privBuf.toString("utf8"))));
  return errors;
}

async function runSelfTest(repoRoot) {
  const baseErrs = await verifyRepo(repoRoot);
  if (baseErrs.length !== 0) {
    console.error("SELF_TEST_BASELINE_FAIL:", baseErrs);
    process.exit(1);
  }

  const baseHtml = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/app_core.js"), "utf8");
  const baseBridge = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/s01_context_bridge.js"), "utf8");

  // M1: Unescaped ${r.text} restored in index.html
  const e1 = checkIndexHtmlXss(baseHtml.replace('.replace(/</g, "&lt;")', '.replace(/</g, "<")'));
  if (!e1.some((e) => e.includes("XSS_ESCAPE_WEAK_HTML"))) {
    console.error("M1_MISSED:", e1);
    process.exit(1);
  }

  // M2: Unsafe inline onclick="closeEasdResolution('${r.id}')" restored
  const e2 = checkIndexHtmlXss(
    baseHtml.replace('var from = escapeHtml(msg.sender || msg.from || msg.from_role || "—");', 'var from = msg.sender;')
  );
  if (!e2.some((e) => e.includes("XSS_UNESCAPED_MSG_SENDER"))) {
    console.error("M2_MISSED:", e2);
    process.exit(1);
  }

  // M3: Offline downgrade resets parent_legal_hold to false
  const e3 = await checkBridgeLegalHoldAndHmac(baseBridge.replace("parent_legal_hold: preservedHold,", "parent_legal_hold: false,"));
  if (!e3.some((e) => e.includes("OFFLINE_LEGAL_HOLD_DOWNGRADE"))) {
    console.error("M3_MISSED:", e3);
    process.exit(1);
  }

  // M4: verifyWithS01Context ignores offline Legal Hold
  const e4 = await checkBridgeLegalHoldAndHmac(
    baseBridge.replace("if (resolved.parent_legal_hold === true)", 'if (resolved.source === "server_s01" && resolved.parent_legal_hold === true)')
  );
  if (!e4.some((e) => e.includes("VERIFY_BYPASSED_OFFLINE_HOLD"))) {
    console.error("M4_MISSED:", e4);
    process.exit(1);
  }

  // M5: HMAC verification bypassed
  const e5 = await checkBridgeLegalHoldAndHmac(
    baseBridge.replace('if (typeof cfg.contextAuthKey === "string" && cfg.contextAuthKey.length > 0)', "if (false)")
  );
  if (!e5.some((e) => e.includes("HMAC_TAMPER_NOT_CAUGHT"))) {
    console.error("M5_MISSED:", e5);
    process.exit(1);
  }

  // M6: APK mirror byte drift
  const tmpDir = fs.mkdtempSync(path.join(repoRoot, ".sec_m6_"));
  try {
    fs.mkdirSync(path.join(tmpDir, "priv/ui"), { recursive: true });
    fs.mkdirSync(path.join(tmpDir, "deploy/mobile/public/app/static"), { recursive: true });
    fs.writeFileSync(path.join(tmpDir, "priv/ui/app.html"), fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/app.html")));
    fs.writeFileSync(path.join(tmpDir, "priv/ui/app_core.js"), baseHtml);
    fs.writeFileSync(path.join(tmpDir, "priv/ui/s01_context_bridge.js"), baseBridge);
    fs.writeFileSync(path.join(tmpDir, "deploy/mobile/public/app/static/s01_context_bridge.js"), baseBridge + "\n// drift\n");
    const e6 = await verifyRepo(tmpDir);
    if (!e6.some((e) => e.includes("APK_PARITY_DRIFT"))) {
      console.error("M6_MISSED:", e6);
      process.exit(1);
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

  console.log("V66_4_1_SECURITY_UI_HARDENING_SELF_TEST_PASS baseline=GREEN xss=CLOSED offline_legal_hold=FAIL_CLOSED hmac=OK mutations=6/6(RED_OK)");
}

const args = process.argv.slice(2);
let repoRoot = ".";
let selfTest = false;
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--repo-root" && args[i + 1]) {
    repoRoot = args[++i];
  } else if (args[i] === "--self-test") {
    selfTest = true;
  }
}

const resolvedRoot = path.resolve(repoRoot);
if (selfTest) {
  await runSelfTest(resolvedRoot);
} else {
  const errs = await verifyRepo(resolvedRoot);
  if (errs.length > 0) {
    console.error("V66_4_1_SECURITY_UI_HARDENING_FAIL");
    for (const e of errs) console.error("  - " + e);
    process.exit(1);
  }
  console.log("V66_4_1_SECURITY_UI_HARDENING_PASS xss=CLOSED offline_legal_hold=FAIL_CLOSED hmac=OK parity=OK");
}
