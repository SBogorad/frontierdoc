// Автономные тесты пакета «Лапласа»/«Архимеда» v62.0.0:
// EXTENDED калибровка Монте-Карло (config/mps_monte_carlo_profiles_v62.json,
// 7 профилей incl. 2 эпохи) в студии «Маршруты и Монте-Карло» (priv/ui/route_studio.js),
// совместимость с Rust board-core (durationDistribution: "triangular", min <= mode <= max),
// побайтовое офлайн-зеркало JSON, service worker precache и Clean-Room гигиена.
// Запуск: node scripts/test_v62_mc_route_presets.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

const JSON_NAME = "mps_monte_carlo_profiles_v62.json";
const STATIC_PATH = "/app/static/" + JSON_NAME;
const REQUIRED_IDS = [
  "mps_overall", "land_expropriation", "tariffs", "staffing", "charter",
  "epoch_1881_1901", "epoch_1902_1913",
];
const cfgPath = path.join(rootDir, "config", JSON_NAME);
const uiJsonPath = uiAssetPath(rootDir, "priv/ui/" + JSON_NAME);
const rsPath = uiAssetPath(rootDir, "priv/ui/route_studio.js");
const cssPath = uiAssetPath(rootDir, "priv/ui/app.css");
const swPath = uiAssetPath(rootDir, "priv/ui/sw.js");

const cfgBytes = fs.readFileSync(cfgPath);
const cfg = JSON.parse(cfgBytes.toString("utf8"));
const rsCode = fs.readFileSync(rsPath, "utf8");

function makeSandbox() {
  return {
    window: {},
    Intl, JSON, Math, Number, String, Array, Object, Set,
    Event: class { constructor(t) { this.type = t; } },
    MutationObserver: class { observe() {} },
    document: {
      readyState: "loading",
      addEventListener: () => {},
      querySelector: () => null,
      body: { contains: () => false },
    },
  };
}

test("1. route_studio.js and sw.js pass vm.Script syntax check", () => {
  new vm.Script(rsCode, { filename: "route_studio.js" });
  new vm.Script(fs.readFileSync(swPath, "utf8"), { filename: "sw.js" });
});

test("2. v62 config has all 7 profile IDs and exact byte-for-byte offline mirror", () => {
  assert.equal(cfg.schema_version, "mps_mc_profiles_v62");
  assert.deepEqual(Object.keys(cfg.profiles).sort(), [...REQUIRED_IDS].sort());
  assert.ok(fs.existsSync(uiJsonPath), "Missing priv/ui/" + JSON_NAME);
  const mirrorBytes = fs.readFileSync(uiJsonPath);
  assert.equal(Buffer.compare(cfgBytes, mirrorBytes), 0, "Offline mirror must be byte-for-byte copy of config");
  assert.ok(
    !fs.existsSync(uiAssetPath(rootDir, "priv/ui/mps_monte_carlo_profiles_v61.json")),
    "Obsolete v61 offline mirror must be removed"
  );
});

test("3. Embedded profiles in route_studio.js match v62 config (incl. 5.62x PERT)", () => {
  const sandbox = makeSandbox();
  vm.runInNewContext(rsCode, sandbox);
  const api = sandbox.window.FrontierRouteStudio;
  assert.ok(api && typeof api.buildMcModel === "function", "FrontierRouteStudio.buildMcModel missing");
  assert.deepEqual(api.getMcProfiles(), cfg.profiles, "Embedded MC profiles diverged from v62 config");
  assert.ok(!rsCode.includes("mps_monte_carlo_profiles_v61.json"), "Stale v61 fetch path in route_studio.js");
});

test("4. Rendered #fd-mc-preset-select has all 7 Russian titles with n/p50/p95 metadata and both mode buttons", () => {
  let slotHtml = "";
  const slot = { dataset: {}, innerHTML: "" };
  const host = {
    dataset: {},
    addEventListener: () => {},
    querySelector: (sel) => (sel === '[data-route-studio-slot="1"]' ? slot : null),
    appendChild: () => {},
  };
  const sandbox = makeSandbox();
  sandbox.document.readyState = "complete";
  sandbox.document.querySelector = (sel) => (sel === "#route-studio" ? host : null);
  sandbox.document.body.contains = (node) => node === host;
  sandbox.document.createElement = () => ({ dataset: {}, innerHTML: "" });
  vm.runInNewContext(rsCode, sandbox);
  slotHtml = slot.innerHTML;
  assert.ok(slotHtml.includes('id="fd-mc-preset-select"'), "Missing #fd-mc-preset-select dropdown");
  for (const id of REQUIRED_IDS) {
    const p = cfg.profiles[id];
    assert.ok(slotHtml.includes('<option value="' + id + '"'), "Missing dropdown option " + id);
    assert.ok(slotHtml.includes(p.title_ru), "Missing Russian title for " + id);
    assert.ok(
      slotHtml.includes("n=" + p.sample_size_n + ", p50=" + p.empirical_days.p50 + " дн., p95=" + p.empirical_days.p95 + " дн."),
      "Missing n/p50/p95 metadata for " + id
    );
  }
  assert.ok(slotHtml.includes('data-mc-mode="paper"') && slotHtml.includes("Бумажный МПС"), "Missing paper mode toggle");
  assert.ok(slotHtml.includes('data-mc-mode="assisted"') && slotHtml.includes("FrontierDoc (5.62x)"), "Missing assisted mode toggle");
  assert.ok(slotHtml.includes(".studio-mc-select") || slotHtml.includes('class="studio-mc-select"'), "Missing selector styling class");
});

test("5. board-core triangular PERT models valid for all 7 profiles x 2 modes", () => {
  const sandbox = makeSandbox();
  vm.runInNewContext(rsCode, sandbox);
  const api = sandbox.window.FrontierRouteStudio;
  assert.equal(Object.keys(api.getMcProfiles()).length, 7);
  const dayMs = 86400000;

  for (const id of REQUIRED_IDS) {
    const prof = cfg.profiles[id];
    for (const mode of ["paper", "assisted"]) {
      const model = api.buildMcModel(id, mode);
      assert.ok(Array.isArray(model.nodes) && model.nodes.length === 5, "Bad nodes count for " + id + "/" + mode);
      assert.ok(Array.isArray(model.flows) && model.flows.length === 4, "Bad flows count for " + id + "/" + mode);
      assert.ok(typeof model.slaTargetMs === "number" && model.slaTargetMs > 0, "Missing slaTargetMs for " + id + "/" + mode);
      const tasks = model.nodes.filter((n) => n.type === "task");
      assert.equal(tasks.length, 3, "Bad task count for " + id + "/" + mode);
      for (const t of tasks) {
        assert.equal(t.durationDistribution, "triangular", "Must use board-core triangular distribution");
        assert.ok(
          t.durationMinMs > 0 && t.durationMinMs <= t.durationModeMs && t.durationModeMs <= t.durationMaxMs,
          "Invalid triangular bounds in " + id + "/" + mode + ": " +
            [t.durationMinMs, t.durationModeMs, t.durationMaxMs].join("/")
        );
      }
      assert.deepEqual(JSON.parse(JSON.stringify(model.mcProfileMeta)), {
        profile_id: id,
        mode,
        sample_size_n: prof.sample_size_n,
        p50_days: prof.empirical_days.p50,
        p95_days: prof.empirical_days.p95,
      }, "mcProfileMeta out of sync for " + id + "/" + mode);
      const speedup = prof.pert_frontierdoc_assisted.calibration_speedup_factor || 5.62;
      const slaDays = mode === "assisted"
        ? Math.max(1, Math.round(prof.empirical_days.p90 / speedup))
        : prof.empirical_days.p90;
      assert.equal(model.slaTargetMs, slaDays * dayMs, "v62 PERT/SLA mismatch for " + id + "/" + mode);
    }
    const total = (mode) => api.buildMcModel(id, mode).nodes
      .filter((n) => n.type === "task")
      .reduce((sum, t) => sum + t.durationModeMs, 0);
    assert.ok(total("assisted") < total("paper"), "Assisted mode must be faster than paper for " + id);
  }
});

test("6. Dynamic overlay fetch points at /app/static v62 JSON only", () => {
  assert.ok(rsCode.includes("fetch('" + STATIC_PATH + "')"), "Missing dynamic overlay fetch of v62 JSON");
  assert.ok(!rsCode.includes("v61.json"), "Stale v61 JSON path in route_studio.js");
});

test("7. Service Worker precache is ADR-012 core-only and has no legacy/historical assets", () => {
  const sw = fs.readFileSync(swPath, "utf8");
  const start = sw.indexOf("const PRECACHE_URLS = [");
  const end = sw.indexOf("];", start);
  assert.ok(start >= 0 && end > start, "sw.js PRECACHE_URLS block missing");
  const precache = sw.slice(start, end);
  // ADR-012 §3.1/§4: root HTML /app is network-only, never precached.
  assert.ok(!precache.includes('\"/app\"'), "sw.js must NOT precache root /app (ADR-012 network-only)");
  for (const core of [
    '\"/app/static/tokens.css\"',
    '\"/app/static/app_core.js\"',
    '\"/app/static/cms_auth_panel.js\"',
    '\"/app/static/cms_groups_admin_panel.js\"',
    '\"/app/static/s01_document_editor_panel.js\"',
    '\"/app/static/personal_ai_assistant_widget.js\"',
    '\"/app/static/s01_document_card_preview.js\"',
    '\"/app/static/s16_process_graph_panel.js\"',
  ]) {
    assert.ok(precache.includes(core), "sw.js missing core precache entry " + core);
  }
  const legacy = [
    "mps_monte_carlo_profiles_v", "v61.json", "1885", "pszri", "bpmn",
    "first_run_onboarding", "imperial_", "tabel_cabinet", "mps_time_machine",
  ];
  for (const marker of legacy) {
    assert.ok(!precache.includes(marker), "sw.js precache leaks legacy/historical asset: " + marker);
  }
  // ADR-012: network-only bypasses must be present in fetch handler.
  for (const bypass of [
    'url.pathname.startsWith(\"/api/\")',
    'url.pathname.startsWith(\"/live/\")',
    'url.pathname === \"/app\" || url.pathname === \"/app/\"',
    'url.pathname === \"/app/static/lustre/build_manifest.json\"',
  ]) {
    assert.ok(sw.includes(bypass), "sw.js missing network-only bypass: " + bypass);
  }
});

test("8. app.css selector styles and Clean-Room MIT hygiene across v62 integration files", () => {
  const css = fs.readFileSync(cssPath, "utf8");
  assert.ok(css.includes(".studio-mc-bar"), "Missing .studio-mc-bar in app.css");
  assert.ok(css.includes(".studio-mc-select"), "Missing .studio-mc-select in app.css");
  const banned = ["турникет", "нитка графика", "€"];
  for (const file of [rsCode, fs.readFileSync(swPath, "utf8"), cfgBytes.toString("utf8"), fs.readFileSync(uiJsonPath, "utf8")]) {
    const low = file.toLowerCase();
    for (const word of banned) {
      assert.ok(!low.includes(word), "Clean-Room violation \"" + word + "\" in v62 integration files");
    }
  }
});

console.log(`V62_MC_ROUTE_PRESETS_TEST_OK ${passed}/${passed} version=62.0.0 profiles=${REQUIRED_IDS.length}`);
