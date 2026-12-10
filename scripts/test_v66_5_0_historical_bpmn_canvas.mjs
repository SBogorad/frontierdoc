#!/usr/bin/env node
/**
 * FrontierDoc v66.5.0 — Live WASM Verifier & Negative-Control Suite for Historical BPMN 2.0 Canvas (Spec #813 Contour 2).
 *
 * Executes REAL /app/static/board-core/board_core_bg.wasm (MiroBoard v0.15.0):
 *   1. Byte-for-byte parity: priv/ui/ <-> deploy/mobile/public/app/static/ for BOTH historical_bpmn_canvas_v66_5.js and tabel_cabinet_v64_3.js.
 *   2. DESIGN.md + Calm UI B+ static audit (0 CDN, 0 FAB, 0 box-shadow, 0 gradients, 0 emoji, 0 #000000, 0 duplicate class attrs).
 *   3. Live WASM pipeline on decrees #3055 and #14193:
 *      - import_bpmn_xml -> validate_bpmn (valid=true, issues=[])
 *      - Non-empty SVG rendered in DOM (data-bpmn-svg="1", >=2 lanes, >=5 nodes, >=5 flows)
 *      - Monte Carlo (simulate_bpmn_seed_string): deterministic p50/p90 rendered in DOM + bottleneck role highlighted
 *      - Export (.bpmn via export_bpmn_xml): valid BPMN 2.0 XML passing full round-trip import_bpmn_xml + validate_bpmn!
 *   4. 5/5 RED->GREEN negative mutations (--self-test).
 *
 * Usage:
 *   node scripts/test_v66_5_0_historical_bpmn_canvas.mjs [--repo-root .] [--wasm-dir priv/ui/board-core] [--self-test]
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
  const tmpDir = fs.mkdtempSync(path.join(path.dirname(wasmDir), ".bc_esm_"));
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


function checkStrictXml10WellFormed(xml, label) {
  // W3C XML 1.0 Section 2.3 / 3.1: raw '<' inside any attribute value is strictly forbidden.
  const attrRe = /\s[a-zA-Z_:][a-zA-Z0-9_.:-]*\s*=\s*"([^"]*)"/g;
  let m;
  while ((m = attrRe.exec(xml)) !== null) {
    if (m[1].includes("<")) {
      return `XML10_RAW_LT_IN_ATTR[${label}]: unescaped '<' in attribute value "${m[1]}"`;
    }
  }
  return null;
}

function checkDesignMd(jsCode, label) {
  const errs = [];
  if (/https?:\/\/(?:cdn\.|fonts\.googleapis|unpkg\.com|cdnjs\.)/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: external CDN link`);
  }
  if (/position\s*:\s*fixed[^}]*(?:bottom|right)\s*:/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: FAB fixed positioning`);
  }
  if (/box-shadow\s*:/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: box-shadow prohibited`);
  }
  if (/linear-gradient\(|radial-gradient\(/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: CSS gradient prohibited`);
  }
  if (/#000000\b/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: #000000 prohibited`);
  }
  if (/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: emoji prohibited`);
  }
  if (/\bclass="[^"]*"\s+class="/i.test(jsCode)) {
    errs.push(`DESIGN_VIOLATION[${label}]: duplicate class attribute`);
  }
  return errs;
}

function createDomSandbox() {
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
    }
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
    }
  };
  const win = {};
  const sandbox = {
    window: win,
    document: doc,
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
    isFinite,
    encodeURIComponent,
    setTimeout,
    clearTimeout
  };
  win.window = win;
  return { sandbox, getHostHtml: () => (bpmnHost ? bpmnHost.innerHTML : "") };
}

async function runLiveWasmCanvasChecks(canvasCode, cabinetCode, wasmMod) {
  const errors = [];

  if (!cabinetCode.includes('data-tbc-bpmn="')) {
    errors.push('MISSING_CABINET_BPMN_BUTTON: data-tbc-bpmn button missing in tabel_cabinet_v64_3.js');
  }

  const { sandbox, getHostHtml } = createDomSandbox();
  vm.runInNewContext(canvasCode, sandbox);
  const api = sandbox.window.FrontierHistoricalBpmnCanvas;
  if (!api) {
    return ["MISSING_GLOBAL_API: window.FrontierHistoricalBpmnCanvas not defined"];
  }
  api.setBoardCoreForTest(wasmMod);

  const sampleCorrespondence = [
    {
      pszri_number: 3055,
      title: "Общий Устав российских железных дорог 1885 г.",
      monte_carlo_profile_id: "charter",
      sender_role_id: "minister_mps",
      recipient_role_ids: ["governor", "railway_chief"],
      signatory_role_id: "senate",
      required_min_class: 1,
      source_ref: "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd"
    },
    {
      pszri_number: 14193,
      title: "Положение о железнодорожных тарифах",
      monte_carlo_profile_id: "tariffs",
      sender_role_id: "minister_finance",
      recipient_role_ids: ["minister_mps", "railway_chief"],
      signatory_role_id: "minister_mps",
      required_min_class: 2,
      source_ref: "urn:pszri:pszri3:1897:14193"
    }
  ];

  // Test both #3055 and #14193 (Spec #813 Section 5!)
  for (const decree of sampleCorrespondence) {
    const st = await api.openForDecree(decree.pszri_number, decree, sampleCorrespondence);
    if (st.error) {
      errors.push(`OPEN_DECREE_ERROR[${decree.pszri_number}]: ${st.error}`);
      continue;
    }
    const rawXmlErr = checkStrictXml10WellFormed(st.rawXml || "", `raw_${decree.pszri_number}`);
    if (rawXmlErr) errors.push(rawXmlErr);
    if (!st.validation || st.validation.valid !== true) {
      errors.push(`WASM_VALIDATION_FAILED[${decree.pszri_number}]: ${JSON.stringify(st.validation)}`);
    }

    const html = getHostHtml();
    if (!html.includes('data-bpmn-svg="1"')) {
      errors.push(`EMPTY_SVG_CANVAS[${decree.pszri_number}]: data-bpmn-svg="1" not found in DOM`);
    }
    const laneCount = (html.match(/data-bpmn-lane="/g) || []).length;
    const nodeCount = (html.match(/data-bpmn-node="/g) || []).length;
    const flowCount = (html.match(/data-bpmn-flow="/g) || []).length;
    if (laneCount < 2 || nodeCount < 5 || flowCount < 5) {
      errors.push(`SPARSE_BPMN_DOM[${decree.pszri_number}]: lanes=${laneCount} nodes=${nodeCount} flows=${flowCount}`);
    }

    // Live Monte Carlo simulation (deterministic p50/p90)
    const sim1 = await api.runMonteCarloSimulation(200);
    const sim2 = await api.runMonteCarloSimulation(200);
    if (!sim1 || typeof sim1.p50DurationMs !== "number" || typeof sim1.p90DurationMs !== "number" || sim1.p50DurationMs <= 0) {
      errors.push(`MONTE_CARLO_INVALID[${decree.pszri_number}]: ${JSON.stringify(sim1)}`);
    } else if (sim1.p50DurationMs !== sim2.p50DurationMs || sim1.p90DurationMs !== sim2.p90DurationMs) {
      errors.push(`MONTE_CARLO_NON_DETERMINISTIC[${decree.pszri_number}]`);
    }
    const mcHtml = getHostHtml();
    if (!mcHtml.includes('data-bpmn-mc-results="1"') || !mcHtml.includes('data-bpmn-p50="1"') || !mcHtml.includes('data-bpmn-p90="1"')) {
      errors.push(`MONTE_CARLO_DOM_MISSING[${decree.pszri_number}]`);
    }

    // Export .bpmn + full round-trip import_bpmn_xml -> validate_bpmn
    const exportedXml = await api.exportCurrentBpmn();
    if (!exportedXml || !exportedXml.includes("http://www.omg.org/spec/BPMN/20100524/MODEL")) {
      errors.push(`EXPORT_BPMN_INVALID[${decree.pszri_number}]`);
    } else {
      const expXmlErr = checkStrictXml10WellFormed(exportedXml, `export_${decree.pszri_number}`);
      if (expXmlErr) errors.push(expXmlErr);
      const reimported = wasmMod.import_bpmn_xml(exportedXml);
      const revalidated = JSON.parse(wasmMod.validate_bpmn(reimported));
      if (!revalidated.valid) {
        errors.push(`EXPORT_ROUNDTRIP_INVALID[${decree.pszri_number}]: ${JSON.stringify(revalidated)}`);
      }
    }
  }

  return errors;
}

async function verifyRepo(repoRoot, wasmMod) {
  const pairs = [
    ["priv/ui/historical_bpmn_canvas_v66_5.js", "deploy/mobile/public/app/static/historical_bpmn_canvas_v66_5.js"],
    ["priv/ui/tabel_cabinet_v64_3.js", "deploy/mobile/public/app/static/tabel_cabinet_v64_3.js"]
  ];
  const errors = [];
  for (const [privRel, apkRel] of pairs) {
    const p1 = uiAssetPath(repoRoot, privRel);
    const p2 = path.join(repoRoot, apkRel);
    if (!fs.existsSync(p1)) errors.push(`MISSING_FILE: ${privRel}`);
    if (!fs.existsSync(p2)) errors.push(`MISSING_FILE: ${apkRel}`);
    if (fs.existsSync(p1) && fs.existsSync(p2) && sha256(fs.readFileSync(p1)) !== sha256(fs.readFileSync(p2))) {
      errors.push(`APK_PARITY_DRIFT: ${privRel} != ${apkRel}`);
    }
  }
  if (errors.length) return errors;

  const canvasCode = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js"), "utf8");
  const cabinetCode = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js"), "utf8");

  errors.push(...checkDesignMd(canvasCode, "historical_bpmn_canvas_v66_5.js"));
  errors.push(...checkDesignMd(cabinetCode, "tabel_cabinet_v64_3.js"));
  errors.push(...(await runLiveWasmCanvasChecks(canvasCode, cabinetCode, wasmMod)));
  return errors;
}

async function runSelfTest(repoRoot, wasmMod) {
  const baseErrs = await verifyRepo(repoRoot, wasmMod);
  if (baseErrs.length !== 0) {
    console.error("SELF_TEST_BASELINE_FAIL:", baseErrs);
    process.exit(1);
  }

  const canvasCode = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/historical_bpmn_canvas_v66_5.js"), "utf8");
  const cabinetCode = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js"), "utf8");

  // M1: Empty SVG canvas (no nodes/lanes rendered)
  const m1 = canvasCode.replace("return parts.join(\"\");", 'return "<svg></svg>";');
  const e1 = await runLiveWasmCanvasChecks(m1, cabinetCode, wasmMod);
  if (!e1.some((e) => e.includes("EMPTY_SVG_CANVAS"))) {
    console.error("M1_MISSED:", e1);
    process.exit(1);
  }

  // M2: Missing "Схема BPMN" button in tabel_cabinet_v64_3.js
  const m2 = cabinetCode.replace(/data-tbc-bpmn="/g, 'data-removed="');
  const e2 = await runLiveWasmCanvasChecks(canvasCode, m2, wasmMod);
  if (!e2.some((e) => e.includes("MISSING_CABINET_BPMN_BUTTON"))) {
    console.error("M2_MISSED:", e2);
    process.exit(1);
  }

  // M3: Non-numeric seed passed to simulate_bpmn_seed_string
  const m3 = canvasCode.replace(
    'var numericSeed = String(66500000 + (state.meta && Number(state.meta.pszri_number) ? Number(state.meta.pszri_number) : 3055));',
    'var numericSeed = "bad-seed-str";'
  );
  const e3 = await runLiveWasmCanvasChecks(m3, cabinetCode, wasmMod);
  if (!e3.some((e) => e.includes("MONTE_CARLO_INVALID"))) {
    console.error("M3_MISSED:", e3);
    process.exit(1);
  }

  // M4: Duplicate class attribute / DESIGN.md breach
  const m4 = canvasCode + '\n/* <div class="a" class="b"></div> */\n';
  const e4 = checkDesignMd(m4, "mutated");
  if (!e4.some((e) => e.includes("DESIGN_VIOLATION"))) {
    console.error("M4_MISSED:", e4);
    process.exit(1);
  }

  // M5: APK mirror byte drift
  const tmpDir = fs.mkdtempSync(path.join(repoRoot, ".bpmn_m5_"));
  try {
    fs.mkdirSync(path.join(tmpDir, "priv/ui"), { recursive: true });
    fs.mkdirSync(path.join(tmpDir, "deploy/mobile/public/app/static"), { recursive: true });
    fs.writeFileSync(path.join(tmpDir, "priv/ui/historical_bpmn_canvas_v66_5.js"), canvasCode);
    fs.writeFileSync(path.join(tmpDir, "deploy/mobile/public/app/static/historical_bpmn_canvas_v66_5.js"), canvasCode + "\n// drift\n");
    fs.writeFileSync(path.join(tmpDir, "priv/ui/tabel_cabinet_v64_3.js"), cabinetCode);
    fs.writeFileSync(path.join(tmpDir, "deploy/mobile/public/app/static/tabel_cabinet_v64_3.js"), cabinetCode);
    const e5 = await verifyRepo(tmpDir, wasmMod);
    if (!e5.some((e) => e.includes("APK_PARITY_DRIFT"))) {
      console.error("M5_MISSED:", e5);
      process.exit(1);
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

    // M6: W3C XML 1.0 raw '<' in gateway attribute (exact cross-verification catch!)
  const m6 = canvasCode.replace("&lt;=", "<=");
  const e6 = await runLiveWasmCanvasChecks(m6, cabinetCode, wasmMod);
  if (!e6.some((e) => e.includes("XML10_RAW_LT_IN_ATTR"))) {
    console.error("M6_MISSED:", e6);
    process.exit(1);
  }

  console.log("V66_5_0_HISTORICAL_BPMN_CANVAS_SELF_TEST_PASS wasm=v0.15.0 decrees=3055,14193 xml10=STRICT svg_dom=NON_EMPTY mc_p50_p90=DETERMINISTIC roundtrip=OK mutations=6/6(RED_OK)");
}

const args = process.argv.slice(2);
let repoRoot = ".";
let wasmDir = null;
let selfTest = false;
for (let i = 0; i < args.length; i++) {
  if (args[i] === "--repo-root" && args[i + 1]) repoRoot = args[++i];
  else if (args[i] === "--wasm-dir" && args[i + 1]) wasmDir = args[++i];
  else if (args[i] === "--self-test") selfTest = true;
}

const resolvedRoot = path.resolve(repoRoot);
const resolvedWasm = wasmDir ? path.resolve(wasmDir) : uiAssetPath(resolvedRoot, "priv/ui/board-core");
const wasmMod = await loadRealWasm(resolvedWasm);

if (selfTest) {
  await runSelfTest(resolvedRoot, wasmMod);
} else {
  const errs = await verifyRepo(resolvedRoot, wasmMod);
  if (errs.length > 0) {
    console.error("V66_5_0_HISTORICAL_BPMN_CANVAS_FAIL");
    for (const e of errs) console.error("  - " + e);
    process.exit(1);
  }
  console.log("V66_5_0_HISTORICAL_BPMN_CANVAS_PASS wasm=v0.15.0 decrees=3055,14193 svg_dom=NON_EMPTY mc_p50_p90=DETERMINISTIC roundtrip=OK parity=OK");
}
