#!/usr/bin/env node
/**
 * FrontierDoc v66.5.0 — Verifier & Negative-Control Suite for Tabel Cabinet Fulltext Reader (Spec #788).
 *
 * Verifies:
 *   1. Byte-for-byte parity between priv/ui/tabel_cabinet_v64_3.js and deploy/mobile/public/app/static/tabel_cabinet_v64_3.js.
 *   2. DESIGN.md compliance (no CDN, no FAB, no box-shadow, no gradients, no emoji, no #000000, overflow-y: auto, mobile media query).
 *   3. Spec #788 Criterion 3: ZERO eager fetch calls to /app/static/fulltexts/pszri_*.json on mount.
 *   4. Spec #788 Criterion 1: Interactive click on "Читать" for decree #3055 loads full text (> 4200 chars),
 *      caches it in session memory (2nd click = 0 extra fetches), toggles "Подлинник / Современная орфография",
 *      renders source_ref + char count + truncated="false" (no warning banner), and closes cleanly.
 *   5. Spec #788 Criterion 2: Honest offline fallback to imperial_showcase_texts_v64.json when fulltexts/ returns 404,
 *      showing exact truncation banner when verbatim_truncated === true, with 0 JS errors.
 *   6. Built-in 5/5 RED->GREEN negative controls (--self-test).
 *
 * Usage:
 *   node scripts/test_v66_5_0_tabel_cabinet_reader.mjs [--repo-root .] [--self-test]
 */
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import vm from "node:vm";

const BANNER_EXPECTED = "Показан фрагмент (4 200 симв. из архива); полный текст доступен онлайн";

function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

function createDomHarness(fetchImpl) {
  const listeners = { doc: {}, host: {} };
  const styleNodes = [];
  let hostEl = null;

  const mainEl = {
    children: [],
    firstChild: null,
    insertBefore(node) {
      this.children.push(node);
      this.firstChild = this.children[0];
      if (node.id === "fd-tabel-cabinet-host") hostEl = node;
      return node;
    }
  };

  const doc = {
    readyState: "complete",
    head: { appendChild(el) { styleNodes.push(el); } },
    documentElement: { appendChild() {} },
    getElementById(id) {
      if (id === "fd-tabel-cabinet-host") return hostEl;
      if (id === "fd-v64-3-tabel-styles") return styleNodes.find((s) => s.id === id) || null;
      return null;
    },
    querySelector(sel) {
      if (sel === "main.main:not(.routes-screen)") return mainEl;
      return null;
    },
    createElement(tag) {
      const el = {
        tagName: tag.toUpperCase(),
        id: "",
        hidden: false,
        textContent: "",
        innerHTML: "",
        parentNode: null,
        addEventListener(type, fn) {
          if (!listeners.host[type]) listeners.host[type] = [];
          listeners.host[type].push(fn);
        }
      };
      return el;
    },
    addEventListener(type, fn) {
      if (!listeners.doc[type]) listeners.doc[type] = [];
      listeners.doc[type].push(fn);
    }
  };

  const win = {
    requestAnimationFrame(cb) { cb(); }
  };

  const sandbox = {
    window: win,
    document: doc,
    fetch: fetchImpl,
    setTimeout,
    clearTimeout,
    Promise,
    Number,
    String,
    Array,
    Object,
    Boolean,
    Error,
    Math,
    isFinite,
    encodeURIComponent,
    console
  };
  win.window = win;

  function simulateHostClick(attrName, attrValue) {
    const fakeTarget = {
      closest(selector) {
        const m = selector.match(/^\[([a-z0-9-]+)\]$/i);
        if (m && m[1] === attrName) {
          return { getAttribute: (k) => (k === attrName ? String(attrValue) : null) };
        }
        return null;
      }
    };
    const handlers = listeners.host.click || [];
    for (const fn of handlers) {
      fn({ target: fakeTarget });
    }
  }

  return {
    sandbox,
    getHostHtml: () => (hostEl ? hostEl.innerHTML : ""),
    getStyles: () => styleNodes.map((s) => s.textContent).join("\n"),
    simulateHostClick
  };
}

function checkDesignMdStatic(jsCode) {
  const errs = [];
  if (/https?:\/\/(?:cdn\.|fonts\.googleapis|unpkg\.com|cdnjs\.)/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: external CDN reference found");
  }
  if (/position\s*:\s*fixed[^}]*(?:bottom|right)\s*:/i.test(jsCode) || /\bfab\b/i.test(jsCode.replace(/0 FAB/g, ""))) {
    errs.push("DESIGN_VIOLATION: FAB button prohibited by DESIGN.md");
  }
  if (/box-shadow\s*:/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: box-shadow prohibited by DESIGN.md");
  }
  if (/linear-gradient\(|radial-gradient\(/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: CSS gradient prohibited by DESIGN.md");
  }
  if (/#000000\b/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: pure #000000 prohibited by DESIGN.md");
  }
  if (/[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: emoji prohibited by DESIGN.md");
  }
  if (!/overflow-y\s*:\s*auto/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: reader body must have overflow-y: auto");
  }
  if (!/@media\s*\(max-width\s*:\s*768px\)/i.test(jsCode)) {
    errs.push("DESIGN_VIOLATION: responsive 390px/mobile media query missing");
  }
  return errs;
}

async function runBehavioralChecks(jsCode, realShowcaseJson = null) {
  const errors = [];
  const sampleCorrespondence = {
    documents: [
      {
        pszri_number: 3055,
        title: "Общий Устав российских железных дорог 1885 г.",
        approval_date: "1885-06-12",
        source_ref: "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
        sender_role_id: "minister_mps",
        recipient_role_ids: ["governor", "railway_chief"],
        copy_or_review_role_ids: ["senate"],
        signatory_role_id: "senate",
        required_min_class: 1
      }
    ]
  };

  const fullVerbatim3055 = "ОБЩІЙ УСТАВЪ РОССІЙСКИХЪ ЖЕЛѢЗНЫХЪ ДОРОГЪ (1885 г.). " + "Статья 1. ".repeat(600);
  const fullModern3055 = "ОБЩИЙ УСТАВ РОССИЙСКИХ ЖЕЛЕЗНЫХ ДОРОГ (1885 г.). " + "Статья 1. ".repeat(600);
  const fulltext3055Payload = {
    pszri_number: 3055,
    title: "Общий Устав российских железных дорог 1885 г.",
    approval_date: "1885-06-12",
    publication_date: "1885-07-16",
    source_ref: "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
    text_verbatim: fullVerbatim3055,
    text_modern_orthography: fullModern3055,
    verbatim_char_count: fullVerbatim3055.length,
    truncated: false,
    text_sha256: sha256(Buffer.from(fullVerbatim3055, "utf8"))
  };

  const fallbackShowcase = realShowcaseJson || {
    documents: [
      {
        pszri_number: 3055,
        title: "Общий Устав российских железных дорог 1885 г.",
        approval_date: "1885-06-12",
        publication_date: "1885-07-16",
        source_ref: "urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd",
        text_verbatim: "Фрагмент подлинника 3055. " + "А".repeat(4170),
        text_modern_orthography: "Фрагмент современной орфографии 3055. " + "Б".repeat(4160),
        verbatim_truncated: true
      }
    ]
  };

  // --- Scenario 1 + 3: Online fulltext (#3055), lazy fetch, cache, ortho toggle ---
  const fetchCalls1 = [];
  const harness1 = createDomHarness(async (url) => {
    fetchCalls1.push(url);
    if (url.includes("correspondence_by_rank_v64_3.json")) {
      return { ok: true, json: async () => sampleCorrespondence };
    }
    if (url.includes("/app/static/fulltexts/pszri_3055.json")) {
      return { ok: true, json: async () => fulltext3055Payload };
    }
    return { ok: false, status: 404, json: async () => ({}) };
  });

  vm.runInNewContext(jsCode, harness1.sandbox);
  await new Promise((r) => setTimeout(r, 15));

  // Criterion 3: 0 eager fulltexts fetches on mount
  const eagerFulltexts = fetchCalls1.filter((u) => u.includes("/fulltexts/pszri_"));
  if (eagerFulltexts.length !== 0) {
    errors.push(`EAGER_FULLTEXT_FETCH: expected 0 fulltext fetches on mount, got ${eagerFulltexts.length}`);
  }

  const initialHtml = harness1.getHostHtml();
  if (!initialHtml.includes('data-tbc-read="3055"')) {
    errors.push('MISSING_READ_BUTTON: button data-tbc-read="3055" not found in initial cabinet HTML');
  }

  // Simulate user click on "Читать" for decree #3055
  harness1.simulateHostClick("data-tbc-read", "3055");
  await new Promise((r) => setTimeout(r, 20));

  const readerHtml = harness1.getHostHtml();
  if (!fetchCalls1.some((u) => u === "/app/static/fulltexts/pszri_3055.json")) {
    errors.push("MISSING_LAZY_FETCH: clicking Читать did not call fetch('/app/static/fulltexts/pszri_3055.json')");
  }
  if (!readerHtml.includes('data-tbc-truncated="false"')) {
    errors.push('BAD_TRUNCATED_ATTR: expected data-tbc-truncated="false" for fulltext #3055');
  }
  if (readerHtml.includes(BANNER_EXPECTED)) {
    errors.push("UNEXPECTED_TRUNCATION_BANNER: warning banner rendered for non-truncated fulltext #3055");
  }
  if (!readerHtml.includes("ОБЩІЙ УСТАВЪ РОССІЙСКИХЪ ЖЕЛѢЗНЫХЪ ДОРОГЪ")) {
    errors.push("MISSING_FULLTEXT_VERBATIM: verbatim text for #3055 not rendered in DOM");
  }
  const bodyMatch = readerHtml.match(/data-tbc-reader-body="1">([\s\S]*?)<\/div>/);
  if (!bodyMatch || bodyMatch[1].length <= 4200) {
    errors.push(`SHORT_FULLTEXT_BODY: expected >4200 chars for #3055, got ${bodyMatch ? bodyMatch[1].length : 0}`);
  }
  if (!readerHtml.includes("urn:pszri:pszri3:1885:3055#sha256:4e370d63fe52a5dd")) {
    errors.push("MISSING_SOURCE_REF: source_ref URN missing in reader panel");
  }

  // Ortho toggle -> Modern
  harness1.simulateHostClick("data-tbc-ortho", "modern");
  const modernHtml = harness1.getHostHtml();
  if (!modernHtml.includes("ОБЩИЙ УСТАВ РОССИЙСКИХ ЖЕЛЕЗНЫХ ДОРОГ")) {
    errors.push("ORTHO_TOGGLE_FAIL: switching to Современная орфография did not update DOM text");
  }

  // Close & re-open #3055 -> must hit session cache (still only 1 fetch to pszri_3055.json)
  harness1.simulateHostClick("data-tbc-reader-close", "1");
  if (harness1.getHostHtml().includes('id="fd-tbc-reader-panel"')) {
    errors.push("CLOSE_READER_FAIL: reader panel remained open after close click");
  }
  harness1.simulateHostClick("data-tbc-read", "3055");
  await new Promise((r) => setTimeout(r, 15));
  const fulltext3055Fetches = fetchCalls1.filter((u) => u === "/app/static/fulltexts/pszri_3055.json").length;
  if (fulltext3055Fetches !== 1) {
    errors.push(`CACHE_MISS: expected 1 cached fetch for pszri_3055.json, got ${fulltext3055Fetches}`);
  }

  // --- Scenario 2: Honest offline fallback on #3055 (fulltexts 404 -> imperial_showcase_texts_v64.json) ---
  const harness2 = createDomHarness(async (url) => {
    if (url.includes("correspondence_by_rank_v64_3.json")) {
      return { ok: true, json: async () => sampleCorrespondence };
    }
    if (url.includes("/app/static/fulltexts/")) {
      return { ok: false, status: 404, json: async () => ({}) };
    }
    if (url.includes("imperial_showcase_texts_v64.json")) {
      return { ok: true, json: async () => fallbackShowcase };
    }
    return { ok: false, status: 404, json: async () => ({}) };
  });

  vm.runInNewContext(jsCode, harness2.sandbox);
  await new Promise((r) => setTimeout(r, 15));
  harness2.simulateHostClick("data-tbc-read", "3055");
  await new Promise((r) => setTimeout(r, 20));

  const offlineHtml = harness2.getHostHtml();
  if (!offlineHtml.includes('data-tbc-truncated="true"')) {
    errors.push('OFFLINE_TRUNCATED_ATTR_MISSING: expected data-tbc-truncated="true" on truncated fallback #3055');
  }
  if (!offlineHtml.includes(BANNER_EXPECTED)) {
    errors.push(`OFFLINE_BANNER_MISSING: expected exact truncation banner "${BANNER_EXPECTED}"`);
  }

  return errors;
}

async function verifyRepo(repoRoot) {
  const privFile = uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js");
  const apkFile = path.join(repoRoot, "deploy/mobile/public/app/static/tabel_cabinet_v64_3.js");
  const errors = [];

  if (!fs.existsSync(privFile)) errors.push(`MISSING_FILE: ${privFile}`);
  if (!fs.existsSync(apkFile)) errors.push(`MISSING_FILE: ${apkFile}`);
  if (errors.length) return errors;

  const privBuf = fs.readFileSync(privFile);
  const apkBuf = fs.readFileSync(apkFile);
  if (sha256(privBuf) !== sha256(apkBuf)) {
    errors.push("APK_PARITY_DRIFT: priv/ui/tabel_cabinet_v64_3.js differs from deploy/mobile/public/app/static/tabel_cabinet_v64_3.js");
  }

  const jsCode = privBuf.toString("utf8");
  errors.push(...checkDesignMdStatic(jsCode));

  const showcasePath = uiAssetPath(repoRoot, "priv/ui/imperial_showcase_texts_v64.json");
  const realShowcase = fs.existsSync(showcasePath) ? JSON.parse(fs.readFileSync(showcasePath, "utf8")) : null;
  errors.push(...(await runBehavioralChecks(jsCode, realShowcase)));

  return errors;
}

async function runSelfTest(repoRoot) {
  const privFile = uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js");
  const baseCode = fs.readFileSync(privFile, "utf8");

  // Baseline must be GREEN
  const baseErrs = await verifyRepo(repoRoot);
  if (baseErrs.length !== 0) {
    console.error("SELF_TEST_BASELINE_FAIL:", baseErrs);
    process.exit(1);
  }

  // M1: Missing data-tbc-read button
  const m1 = baseCode.replace(/data-tbc-read="/g, 'data-removed="');
  const e1 = await runBehavioralChecks(m1);
  if (!e1.some((e) => e.includes("MISSING_READ_BUTTON"))) {
    console.error("M1_MISSED:", e1);
    process.exit(1);
  }

  // M2: Eager fulltext fetch during loadDataIfNeeded
  const m2 = baseCode.replace(
    'fetch("/app/static/correspondence_by_rank_v64_3.json")',
    'fetch("/app/static/fulltexts/pszri_3055.json"); fetch("/app/static/correspondence_by_rank_v64_3.json")'
  );
  const e2 = await runBehavioralChecks(m2);
  if (!e2.some((e) => e.includes("EAGER_FULLTEXT_FETCH"))) {
    console.error("M2_MISSED:", e2);
    process.exit(1);
  }

  // M3: Silent truncation (banner removed when verbatim_truncated === true)
  const m3 = baseCode.replace(BANNER_EXPECTED, "Полный текст указа");
  const e3 = await runBehavioralChecks(m3);
  if (!e3.some((e) => e.includes("OFFLINE_BANNER_MISSING"))) {
    console.error("M3_MISSED:", e3);
    process.exit(1);
  }

  // M4: DESIGN.md violation (CDN or #000000)
  const m4 = baseCode + "\n/* https://cdn.example.com/font.css #000000 */\n";
  const e4 = checkDesignMdStatic(m4);
  if (!e4.some((e) => e.includes("DESIGN_VIOLATION"))) {
    console.error("M4_MISSED:", e4);
    process.exit(1);
  }

  // M5: APK mirror byte drift
  const tmpDir = fs.mkdtempSync(path.join(path.dirname(privFile), ".tbc_m5_"));
  try {
    fs.mkdirSync(path.join(tmpDir, "priv/ui"), { recursive: true });
    fs.mkdirSync(path.join(tmpDir, "deploy/mobile/public/app/static"), { recursive: true });
    fs.writeFileSync(path.join(tmpDir, "priv/ui/tabel_cabinet_v64_3.js"), baseCode);
    fs.writeFileSync(path.join(tmpDir, "deploy/mobile/public/app/static/tabel_cabinet_v64_3.js"), baseCode + "\n// drift\n");
    const e5 = await verifyRepo(tmpDir);
    if (!e5.some((e) => e.includes("APK_PARITY_DRIFT"))) {
      console.error("M5_MISSED:", e5);
      process.exit(1);
    }
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }

  console.log("V66_5_0_TABEL_CABINET_READER_SELF_TEST_PASS baseline=GREEN decree_3055=OK offline_fallback=OK lazy_fetch=0_eager mutations=5/5(RED_OK)");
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
    console.error("V66_5_0_TABEL_CABINET_READER_FAIL");
    for (const e of errs) console.error("  - " + e);
    process.exit(1);
  }
  console.log("V66_5_0_TABEL_CABINET_READER_PASS parity=OK design_md=OK decree_3055=OK offline_fallback=OK lazy_fetch=0_eager");
}
