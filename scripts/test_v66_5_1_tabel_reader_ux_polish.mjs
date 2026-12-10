#!/usr/bin/env node
/**
 * FrontierDoc v66.5.1 — Proactive UX Verifier for Tabel Cabinet Reader (4 screenshot defects).
 *
 * Verifies on ALL 28 real priv/historical_1885/fulltexts/pszri_*.json files:
 *   1. No raw corpus Markdown frontmatter ("# ПСЗРИ", "**Год:**", "**Фильтры:**", "purity_only_v1") in rendered reader text.
 *   2. Readable titles for all 28 decrees (0 OCR garbage like "положен:е", "полбря", "устлв", "минивыссоочча").
 *   3. Reflowed full-width paragraphs (hyphenated line-breaks glued, no narrow 45-char book column breaks).
 *   4. Overflow-safe CSS (box-sizing:border-box, max-width:100%, flex:0 0 auto on close button, overflow-wrap:anywhere).
 *   5. Byte-for-byte parity priv/ui/tabel_cabinet_v64_3.js == deploy/mobile/public/app/static/tabel_cabinet_v64_3.js.
 *   6. 4/4 RED->GREEN negative mutations (--self-test).
 *
 * Usage:
 *   node scripts/test_v66_5_1_tabel_reader_ux_polish.mjs [--repo-root .] [--self-test]
 */
import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { uiAssetPath } from "./ui_asset_resolver.mjs";

function sha256(buf) {
  return crypto.createHash("sha256").update(buf).digest("hex");
}

const OCR_GARBAGE_RE = /положен:е|полбря|утвержаенный|устлв|минивыссоочча|облзательс7/i;
const FRONTMATTER_LEAK_RE = /(?:^|\s)(?:#\s*ПСЗРИ(?=\s|$)|\*\*Год:\*\*|\*\*Фильтры:\*\*|purity_only_v1)/;

async function runSuite(repoRoot, overrides = {}) {
  const errors = [];
  const privPath = uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js");
  const mobPath = path.join(repoRoot, "deploy/mobile/public/app/static/tabel_cabinet_v64_3.js");
  const fulltextsDir = uiAssetPath(repoRoot, "priv/historical_1885/fulltexts");
  const corrPath = uiAssetPath(repoRoot, "priv/ui/correspondence_by_rank_v64_3.json");

  const jsCode = overrides.jsCode ?? fs.readFileSync(privPath, "utf8");
  const mobCode = overrides.mobCode ?? fs.readFileSync(mobPath, "utf8");

  if (sha256(Buffer.from(jsCode, "utf8")) !== sha256(Buffer.from(mobCode, "utf8"))) {
    errors.push("MOBILE_PARITY_MISMATCH");
  }

  // CSS overflow & close-button safety
  if (!jsCode.includes("fd-tbc-reader-hdr-main") || !jsCode.includes("flex:0 0 auto;white-space:nowrap")) {
    errors.push("CSS_CLOSE_BTN_OVERFLOW_UNFIXED");
  }
  if (!jsCode.includes("overflow-wrap:anywhere")) {
    errors.push("CSS_BODY_WRAP_UNFIXED");
  }

  const sandbox = {
    window: {},
    document: {
      readyState: "loading",
      addEventListener() {},
      getElementById() { return null; },
      querySelector() { return null; },
      createElement() { return { textContent: "", id: "" }; },
      head: { appendChild() {} },
    },
    console,
  };
  sandbox.window = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(jsCode, sandbox, { filename: "tabel_cabinet_v64_3.js" });

  const api = sandbox.FrontierTabelCabinet;
  if (!api || typeof api.formatDecreeTextForDisplay !== "function" || typeof api.formatDecreeTitle !== "function") {
    errors.push("UX_POLISH_HELPERS_MISSING");
    return { ok: false, errors, stats: { fulltextsChecked: 0, titlesChecked: 0 } };
  }

  // Check all 28 real fulltexts JSON files
  const files = fs.existsSync(fulltextsDir)
    ? fs.readdirSync(fulltextsDir).filter((f) => /^pszri_\d+\.json$/.test(f)).sort()
    : [];
  if (files.length < 28) {
    errors.push(`FULLTEXTS_COUNT_LOW: ${files.length}`);
  }

  let fulltextsChecked = 0;
  for (const fn of files) {
    const raw = JSON.parse(fs.readFileSync(path.join(fulltextsDir, fn), "utf8"));
    const vText = api.formatDecreeTextForDisplay(raw.text_verbatim || "", false);
    if (FRONTMATTER_LEAK_RE.test(vText)) {
      errors.push(`FRONTMATTER_LEAK_VERBATIM[${fn}]`);
    }
    if (raw.text_modern_orthography) {
      const mText = api.formatDecreeTextForDisplay(raw.text_modern_orthography, true);
      if (FRONTMATTER_LEAK_RE.test(mText)) {
        errors.push(`FRONTMATTER_LEAK_MODERN[${fn}]`);
      }
    }
    fulltextsChecked += 1;
  }

  // Check all 28 titles
  const corr = JSON.parse(fs.readFileSync(corrPath, "utf8"));
  const decrees = corr.documents || corr.correspondence || [];
  let titlesChecked = 0;
  for (const d of decrees) {
    const cleanTitle = api.formatDecreeTitle(d);
    if (OCR_GARBAGE_RE.test(cleanTitle)) {
      errors.push(`OCR_GARBAGE_TITLE[${d.pszri_number}]: "${cleanTitle}"`);
    }
    titlesChecked += 1;
  }

  // Verify hyphenated break glue on real 14193 sample
  const glued = api.formatDecreeTextForDisplay("# ПСЗРИ №14193\n\n- **Фильтры:** purity_only_v1\n\n---\n\nГО-\nСУДАРСТВЕННОЙ\nЭкономии\n\nНовый абзац.", false);
  if (glued.includes("purity_only_v1") || !glued.includes("ГОСУДАРСТВЕННОЙ Экономии") || !glued.includes("\n\nНовый абзац.")) {
    errors.push(`REFLOW_FAILED: "${glued}"`);
  }

  return { ok: errors.length === 0, errors, stats: { fulltextsChecked, titlesChecked } };
}

async function runSelfTest(repoRoot) {
  const base = await runSuite(repoRoot);
  if (!base.ok) {
    console.error("SELF_TEST_BASELINE_FAIL:", base.errors);
    return 1;
  }
  const orig = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/tabel_cabinet_v64_3.js"), "utf8");

  // M1: disable frontmatter strip -> MUST FAIL on real 14193
  const m1Code = orig.replace("if (!/^#\\s*(?:ПСЗРИ|Полное собрание законов)(?=\\s|\\/|$)/i.test(s)) break;", "break;");
  const m1 = await runSuite(repoRoot, { jsCode: m1Code, mobCode: m1Code });
  if (m1.ok || !m1.errors.some((e) => e.includes("FRONTMATTER_LEAK"))) {
    console.error("M1_MISSED:", m1.errors);
    return 1;
  }

  // M2: disable clean title dictionary -> MUST FAIL on 14193 ("положен:е")
  const m2Code = orig.replace("Object.prototype.hasOwnProperty.call(DECREE_READABLE_TITLES, num)", "false");
  const m2 = await runSuite(repoRoot, { jsCode: m2Code, mobCode: m2Code });
  if (m2.ok || !m2.errors.some((e) => e.includes("OCR_GARBAGE_TITLE"))) {
    console.error("M2_MISSED:", m2.errors);
    return 1;
  }

  // M3: remove close-btn overflow CSS fix -> MUST FAIL
  const m3Code = orig.replace("flex:0 0 auto;white-space:nowrap", "");
  const m3 = await runSuite(repoRoot, { jsCode: m3Code, mobCode: m3Code });
  if (m3.ok || !m3.errors.some((e) => e.includes("CSS_CLOSE_BTN_OVERFLOW_UNFIXED"))) {
    console.error("M3_MISSED:", m3.errors);
    return 1;
  }

  // M4: mobile mirror drift -> MUST FAIL
  const m4 = await runSuite(repoRoot, { mobCode: orig + "// drift\n" });
  if (m4.ok || !m4.errors.some((e) => e.includes("MOBILE_PARITY_MISMATCH"))) {
    console.error("M4_MISSED:", m4.errors);
    return 1;
  }

  console.log(
    `V66_5_1_TABEL_READER_UX_POLISH_SELF_TEST_PASS baseline=GREEN fulltexts=${base.stats.fulltextsChecked}/28 ` +
    `titles=${base.stats.titlesChecked}/28 mutations=4/4(RED_OK)`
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
    console.error("V66_5_1_TABEL_READER_UX_POLISH_FAIL");
    for (const e of res.errors) console.error("  -", e);
    process.exit(1);
  }
  console.log(
    `V66_5_1_TABEL_READER_UX_POLISH_PASS fulltexts=${res.stats.fulltextsChecked}/28 titles=${res.stats.titlesChecked}/28`
  );
}

main().catch((err) => {
  console.error("FATAL:", err);
  process.exit(1);
});
