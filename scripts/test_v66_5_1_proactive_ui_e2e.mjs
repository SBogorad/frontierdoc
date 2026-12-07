#!/usr/bin/env node
/**
 * FrontierDoc v66.5.1 — Proactive UI End-to-End & Adversarial QA Suite.
 *
 * Implements the 2026-12-07 Proactive QA Standard for Layer II UI:
 *   1. HTML-Driven Script Loading: parses real priv/ui/app.html <script src="/app/static/...">
 *      and loads tabel_cabinet_v64_3.js + historical_bpmn_canvas_v66_5.js ONLY if wired in app.html.
 *      (Catches the exact v66.5.0 live VPS gap where module unit tests passed while app.html lacked <script>.)
 *   2. Exhaustive 28/28 Historical Decrees on REAL board_core_bg.wasm (v0.15.0):
 *      - Strict W3C XML 1.0 attribute check (0 raw '<' in attributes)
 *      - import_bpmn_xml -> validate_bpmn (valid=true, issues=[])
 *      - simulate_bpmn_seed_string deterministic p50/p90
 *      - export_bpmn_xml -> round-trip import_bpmn_xml -> validate_bpmn
 *   3. Adversarial & Fault-Injection Vectors:
 *      - XSS payloads (<img src=x onerror=alert(1)>, "><script>alert(1)</script>), NBSP (\u00A0),
 *        boundary numbers (0, -1, 999999), HTTP 500 & truncated JSON fallback.
 *   4. Reverse SW PRECACHE Parity: verifies app.html /app/static/*.js are present in priv/ui/sw.js PRECACHE.
 *   5. 4/4 RED->GREEN Mutation Self-Test (--self-test).
 *
 * Usage:
 *   node scripts/test_v66_5_1_proactive_ui_e2e.mjs [--repo-root .] [--self-test]
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { pathToFileURL } from "node:url";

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
  while ((m = re.exec(appHtml)) !== null) {
    out.push(m[1]);
  }
  return out;
}

function parseSwPrecache(swJs) {
  const m = /const\s+PRECACHE\s*=\s*\[([\s\S]*?)\];/.exec(swJs);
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
    if (m[1].includes("<")) {
      return `XML10_RAW_LT_IN_ATTR[${label}]: "${m[1]}"`;
    }
  }
  if (/<script\b/i.test(xml)) {
    return `XSS_SCRIPT_IN_XML[${label}]`;
  }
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
  const win = {
    location: { href: "http://127.0.0.1:4000/app" },
    addEventListener() {},
  };
  const sandbox = {
    window: win,
    document: doc,
    console,
    fetch: fetchImpl,
    setTimeout,
    clearTimeout,
    URL,
    Blob,
  };
  win.window = win;
  win.document = doc;
  win.fetch = fetchImpl;
  return { sandbox, win, getBpmnHost: () => bpmnHost };
}

async function runSuite(repoRoot, overrides = {}) {
  const errors = [];
  const appHtmlPath = path.join(repoRoot, "priv/ui/app.html");
  const swJsPath = path.join(repoRoot, "priv/ui/sw.js");
  const corrPath = path.join(repoRoot, "priv/ui/correspondence_by_rank_v64_3.json");
  const wasmDir = path.join(repoRoot, "priv/ui/board-core");

  const appHtml = overrides.appHtml ?? fs.readFileSync(appHtmlPath, "utf8");
  const swJs = overrides.swJs ?? fs.readFileSync(swJsPath, "utf8");
  const corr = JSON.parse(fs.readFileSync(corrPath, "utf8"));
  const decrees = corr.documents || corr.correspondence || [];
  if (decrees.length < 28) {
    errors.push(`DECREES_COUNT_LOW: got ${decrees.length}, expected >= 28`);
  }

  // 1. HTML-Driven Script Loading (only load scripts actually present in app.html!)
  const wiredScripts = parseAppHtmlScripts(appHtml);
  const wiredSet = new Set(wiredScripts);
  const requiredInHtml = [
    "/app/static/tabel_cabinet_v64_3.js",
    "/app/static/historical_bpmn_canvas_v66_5.js",
  ];
  for (const s of requiredInHtml) {
    if (!wiredSet.has(s)) {
      errors.push(`HTML_SCRIPT_NOT_WIRED: ${s} missing from priv/ui/app.html`);
    }
  }

  // 2. Reverse SW PRECACHE check
  const precache = parseSwPrecache(swJs);
  for (const s of wiredScripts) {
    if (!precache.has(s)) {
      errors.push(`SW_PRECACHE_MISSING: ${s} loaded in app.html but absent in priv/ui/sw.js PRECACHE`);
    }
  }

  // Load real WASM
  const wasmMod = await loadRealWasm(wasmDir);

  // Build sandbox with fault-injecting fetch (HTTP 500 + malformed JSON for API endpoints)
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

  // Execute ONLY scripts actually wired in app.html for BPMN canvas
  if (wiredSet.has("/app/static/historical_bpmn_canvas_v66_5.js")) {
    const canvasCode = overrides.canvasJs ?? fs.readFileSync(
      path.join(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js"),
      "utf8"
    );
    vm.runInContext(canvasCode, sandbox, { filename: "historical_bpmn_canvas_v66_5.js" });
  }

  const api = win.FrontierHistoricalBpmnCanvas;
  if (!api || typeof api.buildDeterministicHistoricalBpmnXml !== "function") {
    errors.push("RUNTIME_BPMN_API_MISSING: window.FrontierHistoricalBpmnCanvas unavailable via app.html scripts");
    return { ok: false, errors, stats: { decreesChecked: 0, adversarialChecked: 0 } };
  }

  // 3. Exhaustive 28/28 decrees check against REAL board_core_bg.wasm
  let decreesChecked = 0;
  for (const doc of decrees) {
    const num = doc.pszri_number;
    const xml = api.buildDeterministicHistoricalBpmnXml(doc, corr.rank_catalog || []);
    const xmlErr = checkStrictXml10(xml, `decree_${num}`);
    if (xmlErr) {
      errors.push(xmlErr);
      continue;
    }
    const modelJson = wasmMod.import_bpmn_xml(xml);
    const val = JSON.parse(wasmMod.validate_bpmn(modelJson));
    if (!val.valid) {
      errors.push(`WASM_INVALID_BPMN[decree_${num}]: ${JSON.stringify(val.issues || val)}`);
      continue;
    }
    const sim1 = JSON.parse(wasmMod.simulate_bpmn_seed_string(modelJson, String(66510000 + Number(num)), 50));
    const sim2 = JSON.parse(wasmMod.simulate_bpmn_seed_string(modelJson, String(66510000 + Number(num)), 50));
    if (sim1.p50DurationMs !== sim2.p50DurationMs || sim1.p90DurationMs !== sim2.p90DurationMs) {
      errors.push(`WASM_MC_NON_DETERMINISTIC[decree_${num}]`);
    }
    const exportedXml = wasmMod.export_bpmn_xml(modelJson);
    const expErr = checkStrictXml10(exportedXml, `export_${num}`);
    if (expErr) errors.push(expErr);
    const rtVal = JSON.parse(wasmMod.validate_bpmn(wasmMod.import_bpmn_xml(exportedXml)));
    if (!rtVal.valid) {
      errors.push(`WASM_ROUNDTRIP_INVALID[decree_${num}]`);
    }
    decreesChecked += 1;
  }

  // 4. Adversarial & Boundary Vectors (XSS, NBSP, boundary numbers, fault-injected fetch)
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
    if (aerr) {
      errors.push(aerr);
    } else {
      const m = wasmMod.import_bpmn_xml(axml);
      const v = JSON.parse(wasmMod.validate_bpmn(m));
      if (!v.valid) errors.push(`ADVERSARIAL_WASM_INVALID[${adoc.pszri_number}]`);
    }
    adversarialChecked += 1;
  }

  // Fault-injection: API returns HTTP 500, offline fallback must still resolve XML without throwing
  if (typeof api.setWasmModule === "function") {
    api.setWasmModule(wasmMod);
  }
  const res = await api.openForDecree(3055);
  if (!res || res.ok === false) {
    errors.push(`FAULT_INJECTION_FALLBACK_FAILED: ${JSON.stringify(res)}`);
  }

  return {
    ok: errors.length === 0,
    errors,
    stats: {
      wiredScripts: wiredScripts.length,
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

  const origHtml = fs.readFileSync(path.join(repoRoot, "priv/ui/app.html"), "utf8");
  const origSw = fs.readFileSync(path.join(repoRoot, "priv/ui/sw.js"), "utf8");
  const origCanvas = fs.readFileSync(path.join(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js"), "utf8");

  // M1: remove <script> for historical_bpmn_canvas_v66_5.js from app.html -> MUST FAIL
  const m1 = await runSuite(repoRoot, {
    appHtml: origHtml.replace(/<script[^>]*historical_bpmn_canvas_v66_5\.js[^>]*><\/script>/gi, ""),
  });
  if (m1.ok || !m1.errors.some((e) => e.includes("HTML_SCRIPT_NOT_WIRED"))) {
    console.error("M1_MISSED:", m1.errors);
    return 1;
  }

  // M2: inject raw unescaped '<=' into XML attribute -> MUST FAIL
  const m2 = await runSuite(repoRoot, {
    canvasJs: origCanvas.replace("&lt;=", "<="),
  });
  if (m2.ok || !m2.errors.some((e) => e.includes("XML10_RAW_LT_IN_ATTR"))) {
    console.error("M2_MISSED:", m2.errors);
    return 1;
  }

  // M3: inject unescaped XSS <script> into adversarial XML -> MUST FAIL
  const m3 = await runSuite(repoRoot, {
    adversarialXmlOverride: '<definitions><process id="p"><script>alert(1)</script></process></definitions>',
  });
  if (m3.ok || !m3.errors.some((e) => e.includes("XSS_SCRIPT_IN_XML"))) {
    console.error("M3_MISSED:", m3.errors);
    return 1;
  }

  // M4: remove historical_bpmn_canvas_v66_5.js from sw.js PRECACHE -> MUST FAIL
  const m4 = await runSuite(repoRoot, {
    swJs: origSw.replace(/["']\/app\/static\/historical_bpmn_canvas_v66_5\.js["'],?\n?/g, ""),
  });
  if (m4.ok || !m4.errors.some((e) => e.includes("SW_PRECACHE_MISSING"))) {
    console.error("M4_MISSED:", m4.errors);
    return 1;
  }

  console.log(
    `V66_5_1_PROACTIVE_UI_E2E_SELF_TEST_PASS baseline=GREEN decrees=${base.stats.decreesChecked}/28 ` +
    `adversarial=${base.stats.adversarialChecked}/2 fault_injection=OK mutations=4/4(RED_OK)`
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
  if (selfTest) {
    process.exit(await runSelfTest(absRoot));
  }
  const res = await runSuite(absRoot);
  if (!res.ok) {
    console.error("V66_5_1_PROACTIVE_UI_E2E_FAIL");
    for (const e of res.errors) console.error("  -", e);
    process.exit(1);
  }
  console.log(
    `V66_5_1_PROACTIVE_UI_E2E_PASS wired_scripts=${res.stats.wiredScripts} ` +
    `decrees=${res.stats.decreesChecked}/28 adversarial=${res.stats.adversarialChecked}/2 fault_injection=OK`
  );
}

main().catch((err) => {
  console.error("FATAL:", err);
  process.exit(1);
});
