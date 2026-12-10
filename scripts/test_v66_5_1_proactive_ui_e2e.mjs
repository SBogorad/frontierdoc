#!/usr/bin/env node
/**
 * FrontierDoc v66.5.1 (v1.2) — Proactive UI End-to-End & Real 35/35 BPMN Pipeline QA Suite.
 *
 * Implements the 2026-12-07 Proactive QA Standard + RED->GREEN fix for double XOR default flow:
 *   1. HTML-Driven Script Loading (ADR-010/r2.1 core-only): parses real priv/ui/app.html
 *      <script src="/app/static/...">, requires the 3 core scripts and fails closed if any
 *      legacy panel/canvas/bridge is wired into /app. The historical canvas is exercised
 *      from disk as an isolated legacy asset, never via core app.html.
 *   2. ALL 35/35 REAL priv/historical_1885/bpmn/*.bpmn files (28 decrees + 7 profiles) from disk through the EXACT UI pipeline:
 *      import_bpmn_xml -> enrichModelForSimulation -> validate_bpmn (valid=true, issues=[])
 *      -> simulate_bpmn_seed_string (deterministic p50/p90) -> export_bpmn_xml -> round-trip validate_bpmn!
 *   3. Readable Decree Titles Check (all 28 decrees): 0 raw OCR garbage ("полбря", "утвержаенный", "устлв", "минивыссоочча").
 *   4. Adversarial & Fault-Injection Vectors (XSS, NBSP, boundary numbers, HTTP 500 fallback).
 *   5. Reverse SW PRECACHE parity for core scripts + fail-closed legacy-precache check + mobile mirror parity.
 *   6. 5/5 RED->GREEN Mutation Self-Test (--self-test), including M5 double-default XOR regression.
 *
 * Usage:
 *   node scripts/test_v66_5_1_proactive_ui_e2e.mjs [--repo-root .] [--self-test]
 */
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { pathToFileURL } from "node:url";
import { uiAssetPath } from "./ui_asset_resolver.mjs";

function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

async function loadRealWasm(wasmDir) {
  const jsPath = path.join(wasmDir, "board_core.js");
  const wasmPath = path.join(wasmDir, "board_core_bg.wasm");
  if (!fs.existsSync(jsPath) || !fs.existsSync(wasmPath)) {
    throw new Error(`MISSING_BOARD_CORE_WASM in ${wasmDir}`);
  }
  const tmpDir = fs.mkdtempSync(path.join(path.dirname(wasmDir), ".bc_proactive_"));
  try {
    fs.writeFileSync(path.join(tmpDir, "package.json"), '{"type":"module"}\n');
    fs.copyFileSync(jsPath, path.join(tmpDir, "board_core.js"));
    const mod = await import(pathToFileURL(path.join(tmpDir, "board_core.js")).href);
    mod.initSync({ module: fs.readFileSync(wasmPath) });
    return mod;
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

function parseAppHtmlScripts(appHtml) {
  const re = /<script\b[^>]*\bsrc=["'](\/app\/static\/[^"']+\.js)["']/gi;
  const out = [];
  let m;
  while ((m = re.exec(appHtml)) !== null) out.push(m[1]);
  return out;
}

function parseSwPrecache(swJs) {
  const m = /const\s+PRECACHE(?:_URLS)?\s*=\s*\[([\s\S]*?)\];/.exec(swJs);
  if (!m) return new Set();
  const out = new Set();
  const itemRe = /["']([^"']+)["']/g;
  let im;
  while ((im = itemRe.exec(m[1])) !== null) out.add(im[1]);
  return out;
}

function checkStrictXml10(xml, label) {
  const attrRe = /\s[a-zA-Z_:][a-zA-Z0-9_.:-]*\s*=\s*"([^"]*)"/g;
  let m;
  while ((m = attrRe.exec(xml)) !== null) {
    if (m[1].includes("<")) return `XML10_RAW_LT_IN_ATTR[${label}]: "${m[1]}"`;
  }
  if (/<script\b/i.test(xml)) return `XSS_SCRIPT_IN_XML[${label}]`;
  return null;
}

function createSandbox(fetchImpl) {
  let bpmnHost = null;
  const styles = [];
  const mainEl = {
    children: [],
    firstChild: null,
    insertBefore(node) {
      this.children.push(node);
      this.firstChild = this.children[0];
      if (node.id === "fd-historical-bpmn-host") bpmnHost = node;
      return node;
    },
  };
  const doc = {
    readyState: "complete",
    head: { appendChild(el) { styles.push(el); } },
    body: { appendChild(el) { if (el.id === "fd-historical-bpmn-host") bpmnHost = el; } },
    documentElement: { appendChild() {} },
    getElementById(id) {
      if (id === "fd-historical-bpmn-host") return bpmnHost;
      if (id === "fd-v66-5-bpmn-styles") return styles[0] || null;
      return null;
    },
    querySelector(sel) {
      if (sel === "main.main:not(.routes-screen)") return mainEl;
      return null;
    },
    createElement(tag) {
      return { tagName: tag.toUpperCase(), id: "", innerHTML: "", textContent: "", addEventListener() {} };
    },
    addEventListener() {},
  };
  const win = { location: { href: "http://127.0.0.1:4000/app" }, addEventListener() {} };
  const sandbox = { window: win, document: doc, console, fetch: fetchImpl, setTimeout, clearTimeout, URL, Blob };
  win.window = win;
  win.document = doc;
  win.fetch = fetchImpl;
  return { sandbox, win, getBpmnHost: () => bpmnHost };
}

const OCR_GARBAGE_PATTERNS = [
  /полбря/i,
  /утвержаенный/i,
  /устлв/i,
  /минивыссоочча/i,
  /облзательс7/i,
  /91ъ\.15/i,
];

async function runSuite(repoRoot, overrides = {}) {
  const errors = [];
  const appHtmlPath = uiAssetPath(repoRoot, "priv/ui/app.html");
  const swJsPath = uiAssetPath(repoRoot, "priv/ui/sw.js");
  const corrPath = uiAssetPath(repoRoot, "priv/ui/correspondence_by_rank_v64_3.json");
  const wasmDir = uiAssetPath(repoRoot, "priv/ui/board-core");
  const bpmnDir = uiAssetPath(repoRoot, "priv/ui/bpmn");
  const privCanvasPath = uiAssetPath(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js");
  const mobCanvasPath = path.join(repoRoot, "deploy/mobile/public/app/static/historical_bpmn_canvas_v66_5.js");

  const appHtml = overrides.appHtml ?? fs.readFileSync(appHtmlPath, "utf8");
  const swJs = overrides.swJs ?? fs.readFileSync(swJsPath, "utf8");
  const corr = JSON.parse(fs.readFileSync(corrPath, "utf8"));
  const decrees = corr.documents || corr.correspondence || [];

  // 0. Mobile parity for historical_bpmn_canvas_v66_5.js
  if (!overrides.canvasJs && fs.existsSync(mobCanvasPath)) {
    if (sha256(fs.readFileSync(privCanvasPath)) !== sha256(fs.readFileSync(mobCanvasPath))) {
      errors.push("CANVAS_MOBILE_PARITY_MISMATCH: priv/ui vs deploy/mobile/public/app/static");
    }
  }

  // 1. HTML-Driven Script Loading (r2.1 core-only): positive core wiring + fail-closed legacy wiring.
  const wiredScripts = parseAppHtmlScripts(appHtml);
  const wiredSet = new Set(wiredScripts);
  for (const s of [
    "/app/static/s01_document_card_preview.js",
    "/app/static/s16_process_graph_panel.js",
    "/app/static/app_core.js",
  ]) {
    if (!wiredSet.has(s)) errors.push(`CORE_SCRIPT_NOT_WIRED: ${s} missing from priv/ui/app.html`);
  }
  // ADR-010: these legacy assets must NOT be required by the core /app runtime.
  for (const s of [
    "/app/static/tabel_cabinet_v64_3.js",
    "/app/static/historical_bpmn_canvas_v66_5.js",
    "/app/static/messaging_panel_v0_1_0.js",
    "/app/static/s01_context_bridge.js",
  ]) {
    if (wiredSet.has(s)) errors.push(`LEGACY_SCRIPT_WIRED: ${s} must NOT be loaded by priv/ui/app.html`);
  }

  // 2. Reverse SW PRECACHE parity for core scripts + fail-closed legacy check.
  const precache = parseSwPrecache(swJs);
  for (const s of wiredScripts) {
    if (!precache.has(s)) errors.push(`SW_PRECACHE_MISSING: ${s} loaded in app.html but absent in priv/ui/sw.js PRECACHE`);
  }
  for (const s of [
    "/app/static/tabel_cabinet_v64_3.js",
    "/app/static/historical_bpmn_canvas_v66_5.js",
    "/app/static/messaging_panel_v0_1_0.js",
    "/app/static/s01_context_bridge.js",
  ]) {
    if (precache.has(s)) errors.push(`SW_LEGACY_PRECACHE: ${s} must NOT be in priv/ui/sw.js PRECACHE_URLS`);
  }

  const wasmMod = await loadRealWasm(wasmDir);

  const faultFetch = async (url) => {
    const u = String(url);
    if (u.includes("/api/bpms/historical/")) {
      return { ok: false, status: 500, text: async () => "INTERNAL_ERROR", json: async () => { throw new Error("BAD_JSON"); } };
    }
    if (u.includes("/app/static/correspondence_by_rank_v64_3.json")) {
      return { ok: true, status: 200, json: async () => corr, text: async () => JSON.stringify(corr) };
    }
    return { ok: false, status: 404, text: async () => "", json: async () => { throw new Error("404"); } };
  };

  const { sandbox, win } = createSandbox(faultFetch);
  vm.createContext(sandbox);

  // ADR-010: the canvas is an isolated legacy asset, intentionally not wired into /app.
  // Run it directly from disk to keep the substantive 35/35 BPMN + XSS pipeline checks intact.
  const canvasCode = overrides.canvasJs ?? fs.readFileSync(privCanvasPath, "utf8");
  vm.runInContext(canvasCode, sandbox, { filename: "historical_bpmn_canvas_v66_5.js" });

  const api = win.FrontierHistoricalBpmnCanvas;
  if (!api || typeof api.buildDeterministicHistoricalBpmnXml !== "function") {
    errors.push("RUNTIME_BPMN_API_MISSING: window.FrontierHistoricalBpmnCanvas unavailable from isolated canvas asset");
    return { ok: false, errors, stats: { realBpmnChecked: 0, decreesChecked: 0, adversarialChecked: 0 } };
  }

  // 3. ALL 35/35 REAL priv/historical_1885/bpmn/*.bpmn files through exact UI pipeline:
  //    import_bpmn_xml -> enrichModelForSimulation -> validate_bpmn -> simulate_bpmn_seed_string -> export_bpmn_xml
  const realBpmnFiles = fs.existsSync(bpmnDir)
    ? fs.readdirSync(bpmnDir).filter((f) => f.endsWith(".bpmn")).sort()
    : [];
  if (realBpmnFiles.length < 35) {
    errors.push(`REAL_BPMN_FILES_LOW: found ${realBpmnFiles.length}, expected >= 35`);
  }

  let realBpmnChecked = 0;
  for (let i = 0; i < realBpmnFiles.length; i++) {
    const fname = realBpmnFiles[i];
    const xml = fs.readFileSync(path.join(bpmnDir, fname), "utf8");
    const xmlErr = checkStrictXml10(xml, `real_${fname}`);
    if (xmlErr) {
      errors.push(xmlErr);
      continue;
    }
    const rawJson = wasmMod.import_bpmn_xml(xml);
    const rawModel = JSON.parse(rawJson);
    let enrichedModel = rawModel;
    if (typeof api.enrichModelForSimulation === "function") {
      enrichedModel = api.enrichModelForSimulation(rawModel, [], "charter");
    } else {
      // Fallback: if older unpatched script doesn't export enrichModelForSimulation, run openForDecree via real XML fetch
      errors.push("MISSING_EXPORT_ENRICH_MODEL_FOR_SIMULATION");
      break;
    }
    const enrichedJson = JSON.stringify(enrichedModel);
    const val = JSON.parse(wasmMod.validate_bpmn(enrichedJson));
    if (!val.valid || (Array.isArray(val.issues) && val.issues.length > 0)) {
      errors.push(`REAL_BPMN_ENRICHED_INVALID[${fname}]: ${JSON.stringify(val.issues || val)}`);
      continue;
    }
    const seed = String(66510000 + i + 1);
    const sim1 = JSON.parse(wasmMod.simulate_bpmn_seed_string(enrichedJson, seed, 50));
    const sim2 = JSON.parse(wasmMod.simulate_bpmn_seed_string(enrichedJson, seed, 50));
    if (typeof sim1.p50DurationMs !== "number" || sim1.p50DurationMs !== sim2.p50DurationMs || sim1.p90DurationMs !== sim2.p90DurationMs) {
      errors.push(`REAL_BPMN_MC_FAIL[${fname}]`);
      continue;
    }
    const exportedXml = wasmMod.export_bpmn_xml(enrichedJson);
    const expErr = checkStrictXml10(exportedXml, `export_real_${fname}`);
    if (expErr) {
      errors.push(expErr);
      continue;
    }
    const rtVal = JSON.parse(wasmMod.validate_bpmn(wasmMod.import_bpmn_xml(exportedXml)));
    if (!rtVal.valid) {
      errors.push(`REAL_BPMN_ROUNDTRIP_INVALID[${fname}]: ${JSON.stringify(rtVal.issues || rtVal)}`);
      continue;
    }
    realBpmnChecked += 1;
  }

  // 4. Readable OCR-cleaned titles for all 28 decrees
  let decreesChecked = 0;
  for (const doc of decrees) {
    const num = doc.pszri_number;
    const title = typeof api.formatDecreeTitle === "function" ? api.formatDecreeTitle(doc) : String(doc.title || "");
    for (const pat of OCR_GARBAGE_PATTERNS) {
      if (pat.test(title)) {
        errors.push(`OCR_GARBAGE_TITLE[decree_${num}]: "${title}"`);
      }
    }
    const fallbackXml = api.buildDeterministicHistoricalBpmnXml(doc, corr.rank_catalog || []);
    const xmlErr = checkStrictXml10(fallbackXml, `fallback_${num}`);
    if (xmlErr) errors.push(xmlErr);
    decreesChecked += 1;
  }

  // 5. Adversarial & Boundary Vectors
  const adversarialDocs = [
    {
      pszri_number: 0,
      title: 'Указ\u00A0<img src=x onerror=alert(1)> & "test"',
      source_ref: 'urn:pszri:0"><script>alert(1)</script>',
      sender_role_id: "senate",
      recipient_role_ids: ["mps_minister"],
      signatory_role_id: "emperor",
      required_min_class: 0,
      copy_or_review_role_ids: [],
      monte_carlo_profile_id: "charter",
    },
    {
      pszri_number: 999999,
      title: "Граничный тест <= >= & 'quote'",
      source_ref: "urn:pszri:999999",
      sender_role_id: "governor",
      recipient_role_ids: ["road_chief", "mps_minister"],
      signatory_role_id: "senate",
      required_min_class: -1,
      copy_or_review_role_ids: ["minfin"],
      monte_carlo_profile_id: "unknown_profile",
    },
  ];
  let adversarialChecked = 0;
  for (const adoc of adversarialDocs) {
    const axml = overrides.adversarialXmlOverride ?? api.buildDeterministicHistoricalBpmnXml(adoc, corr.rank_catalog || []);
    const aerr = checkStrictXml10(axml, `adversarial_${adoc.pszri_number}`);
    if (aerr) errors.push(aerr);
    else {
      const m = wasmMod.import_bpmn_xml(axml);
      const v = JSON.parse(wasmMod.validate_bpmn(m));
      if (!v.valid) errors.push(`ADVERSARIAL_WASM_INVALID[${adoc.pszri_number}]`);
    }
    adversarialChecked += 1;
  }

  // Fault injection: HTTP 500 fallback
  if (typeof api.setBoardCoreForTest === "function") api.setBoardCoreForTest(wasmMod);
  await api.openForDecree(3055);

  return {
    ok: errors.length === 0,
    errors,
    stats: {
      wiredScripts: wiredScripts.length,
      realBpmnChecked,
      decreesChecked,
      adversarialChecked,
    },
  };
}

async function runSelfTest(repoRoot) {
  const base = await runSuite(repoRoot);
  if (!base.ok) {
    console.error("SELF_TEST_BASELINE_FAIL:", base.errors);
    return 1;
  }

  const origHtml = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/app.html"), "utf8");
  const origSw = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/sw.js"), "utf8");
  const origCanvas = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js"), "utf8");

  // M1: inject a legacy <script> into app.html -> MUST FAIL (fail-closed wiring).
  const m1 = await runSuite(repoRoot, {
    appHtml: origHtml.replace(
      "</body>",
      '<script src="/app/static/historical_bpmn_canvas_v66_5.js" defer></script></body>'
    ),
  });
  if (m1.ok || !m1.errors.some((e) => e.includes("LEGACY_SCRIPT_WIRED"))) {
    console.error("M1_MISSED:", m1.errors);
    return 1;
  }

  // M2: raw '<=' in XML attribute -> MUST FAIL
  const m2 = await runSuite(repoRoot, { canvasJs: origCanvas.replace("&lt;=", "<=") });
  if (m2.ok || !m2.errors.some((e) => e.includes("XML10_RAW_LT_IN_ATTR"))) {
    console.error("M2_MISSED:", m2.errors);
    return 1;
  }

  // M3: XSS <script> in adversarial XML -> MUST FAIL
  const m3 = await runSuite(repoRoot, {
    adversarialXmlOverride: '<definitions><process id="p"><script>alert(1)</script></process></definitions>',
  });
  if (m3.ok || !m3.errors.some((e) => e.includes("XSS_SCRIPT_IN_XML"))) {
    console.error("M3_MISSED:", m3.errors);
    return 1;
  }

  // M4: inject a legacy canvas entry into sw.js PRECACHE_URLS -> MUST FAIL (fail-closed).
  const m4 = await runSuite(repoRoot, {
    swJs: origSw.replace(
      '"/app/static/app_core.js",',
      '"/app/static/app_core.js",\n  "/app/static/historical_bpmn_canvas_v66_5.js",'
    ),
  });
  if (m4.ok || !m4.errors.some((e) => e.includes("SW_LEGACY_PRECACHE"))) {
    console.error("M4_MISSED:", m4.errors);
    return 1;
  }

  // M5: exact VPS v66.5.1 regression — unconditionally set outgoing[0].isDefault = true on real 35 .bpmn -> MUST FAIL
  const m5Canvas = origCanvas.replace(
    "outgoing[kIdx].isDefault = (kIdx === existingDefaultIdx);",
    "outgoing[0].isDefault = true; outgoing[kIdx].isDefault = outgoing[kIdx].isDefault || (kIdx === existingDefaultIdx);"
  );
  const m5 = await runSuite(repoRoot, { canvasJs: m5Canvas });
  if (m5.ok || !m5.errors.some((e) => e.includes("REAL_BPMN_ENRICHED_INVALID"))) {
    console.error("M5_MISSED:", m5.errors);
    return 1;
  }

  console.log(
    `V66_5_1_PROACTIVE_UI_E2E_SELF_TEST_PASS baseline=GREEN real_bpmn=${base.stats.realBpmnChecked}/35 ` +
    `decrees=${base.stats.decreesChecked}/28 adversarial=${base.stats.adversarialChecked}/2 mutations=5/5(RED_OK)`
  );
  return 0;
}

async function main() {
  const args = process.argv.slice(2);
  let repoRoot = ".";
  let selfTest = false;
  for (let i = 0; i < args.length; i++) {
    if (args[i] === "--repo-root" && args[i + 1]) repoRoot = args[++i];
    else if (args[i] === "--self-test") selfTest = true;
  }
  const absRoot = path.resolve(repoRoot);
  if (selfTest) process.exit(await runSelfTest(absRoot));
  const res = await runSuite(absRoot);
  if (!res.ok) {
    console.error("V66_5_1_PROACTIVE_UI_E2E_FAIL");
    for (const e of res.errors) console.error("  -", e);
    process.exit(1);
  }
  console.log(
    `V66_5_1_PROACTIVE_UI_E2E_PASS wired_scripts=${res.stats.wiredScripts} real_bpmn=${res.stats.realBpmnChecked}/35 ` +
    `decrees=${res.stats.decreesChecked}/28 adversarial=${res.stats.adversarialChecked}/2 fault_injection=OK`
  );
}

main().catch((err) => {
  console.error("FATAL:", err);
  process.exit(1);
});
