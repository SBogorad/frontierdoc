#!/usr/bin/env node
/**
 * Proactive verifier + --self-test (13/13 RED_OK) for FrontierDoc dev/v0.1.0 (UI v1.1.1-r3)
 * «Год 1885 — Симуляция» (priv/ui/imperial_year_1885_panel_v0_2.js).
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

function parseArgs(argv) {
  const out = { repoRoot: ".", scenarioPath: null, selfTest: false };
  for (let i = 0; i < argv.length; i++) {
    if (argv[i] === "--repo-root" && argv[i + 1]) out.repoRoot = argv[++i];
    if (argv[i] === "--scenario-path" && argv[i + 1]) out.scenarioPath = argv[++i];
    if (argv[i] === "--self-test") out.selfTest = true;
  }
  return out;
}

function makeMemoryStorage(initial = {}) {
  const map = new Map(Object.entries(initial));
  return {
    get length() { return map.size; },
    key(i) { return Array.from(map.keys())[i] ?? null; },
    getItem(k) { return map.has(k) ? map.get(k) : null; },
    setItem(k, v) { map.set(String(k), String(v)); },
    removeItem(k) { map.delete(k); }
  };
}

function loadPanelFromSource(jsCode, extraGlobals = {}) {
  const sandbox = {
    window: {},
    globalThis: {},
    console,
    Date,
    Math,
    JSON,
    Promise,
    Object,
    Array,
    Number,
    String,
    Boolean,
    Error,
    encodeURIComponent,
    decodeURIComponent,
    ...extraGlobals
  };
  sandbox.window = sandbox;
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  vm.runInContext(jsCode, sandbox);
  return sandbox.FrontierImperialYear1885Panel;
}

function verifySource(jsCode, scenarioContract, appHtml, swJs, coreAppHtml, coreSwJs) {
  const errors = [];

  // 1. DESIGN.md hygiene
  if (/box-shadow/i.test(jsCode)) errors.push("DESIGN_VIOLATION: box-shadow found");
  if (/linear-gradient|radial-gradient/i.test(jsCode)) errors.push("DESIGN_VIOLATION: gradient found");
  if (/#000000\b/i.test(jsCode)) errors.push("DESIGN_VIOLATION: pure black #000000 found");
  if (/https?:\/\/(cdn\.|unpkg\.|fonts\.googleapis)/i.test(jsCode)) errors.push("DESIGN_VIOLATION: external CDN found");

  const api = loadPanelFromSource(jsCode);
  if (!api) {
    errors.push("API_MISSING: FrontierImperialYear1885Panel not exported");
    return errors;
  }
  if (!Array.isArray(api.roles) || api.roles.length !== 5) {
    errors.push("ROLES_COUNT: expected 5 Tabel o rangakh roles");
  }
  if (!Array.isArray(api.months) || api.months.length !== 12) {
    errors.push("MONTHS_COUNT: expected 12 months");
  }

  // 2. Load full 241-act contract if available
  if (scenarioContract) {
    const loaded = api.loadScenarioContract(scenarioContract);
    if (!loaded) errors.push("SCENARIO_LOAD_FAIL: loadScenarioContract returned false");
    const st = api.buildOfflineState(12, []);
    if (st.events.length !== 241) errors.push(`EVENTS_COUNT: expected 241, got ${st.events.length}`);
    if (st.delivered_count !== 241) errors.push(`DELIVERED_COUNT: expected 241, got ${st.delivered_count}`);
    if (st.blocked_count !== 0) errors.push(`BLOCKED_COUNT: expected 0, got ${st.blocked_count}`);

    // Layer split: 19 MPS + 222 other
    const mps = st.events.filter((e) => e.department_layer === "mps_railways_1885");
    const other = st.events.filter((e) => e.department_layer === "other_ministries_1885");
    if (mps.length !== 19) errors.push(`MPS_LAYER_COUNT: expected 19, got ${mps.length}`);
    if (other.length !== 222) errors.push(`OTHER_LAYER_COUNT: expected 222, got ${other.length}`);

    // Zero-act months check in MPS layer (months 10 & 11 = 0 acts)
    const mpsCounts = api.getMonthCounts(mps);
    if (mpsCounts[10] !== 0 || mpsCounts[11] !== 0) {
      errors.push(`ZERO_ACT_MONTHS_FAIL: expected 0 MPS acts in Oct/Nov, got ${mpsCounts[10]}/${mpsCounts[11]}`);
    }
  }

  // 3. Render main view on Act #3055 + Lean 4 modal (8/8) + BPMN modal
  api.setStateForTest({
    current_month: 12,
    selected_month_only: false,
    layer_filter: "all",
    stream_filter: "all",
    selected_event_id: 122,
    lean4_modal_open: true,
    bpmn_modal_open: true,
    bpmn_zoom: 120,
    bpmn_fullscreen: true
  });
  const html = api.renderPanelHtml();

  // Action budget <= 5
  const primaryActions = html.match(/data-primary-action="1"/g) || [];
  if (primaryActions.length === 0 || primaryActions.length > 5) {
    errors.push(`ACTION_BUDGET: expected 1..5 primary actions, got ${primaryActions.length}`);
  }

  // Aegis Req 1: Act #3055 excerpt_only + 939-знаковая выдержка + no unverified Art.1 verbatim quote
  if (!html.includes("excerpt_only") || !html.includes("ocr_header_939_chars") || !html.includes("939-знаковая выдержка (не полный текст Устава)")) {
    errors.push("AEGIS_REQ1_FAIL: Act #3055 must display excerpt_only and '939-знаковая выдержка (не полный текст Устава)'");
  }
  if (html.includes("Перевозка пассажиров и грузов по железным дорогам")) {
    errors.push("AEGIS_REQ1_UNVERIFIED_QUOTE: forbidden unverified Art. 1 quote found");
  }

  // Lean 4 8/8 theorems
  const requiredTheorems = [
    "class_hierarchy_enforced",
    "no_self_approval",
    "year_schedule_acyclic",
    "propp_formula_completeness",
    "negative_cases_blocked_fail_closed",
    "merkle_year_chain_continuity",
    "desk_routing_invariant_1811",
    "strict_year1885_pszri_bounds"
  ];
  for (const th of requiredTheorems) {
    if (!html.includes(th)) errors.push(`LEAN4_THEOREM_MISSING: ${th}`);
  }

  // BPMN zoom 40%-300% + fullscreen
  if (api.clampBpmnZoom(10) !== 40 || api.clampBpmnZoom(500) !== 300 || api.clampBpmnZoom(145) !== 145) {
    errors.push("BPMN_ZOOM_CLAMP_FAIL: expected 40..300% bounds");
  }
  if (!html.includes("fy85-bpmn-fullscreen") || !html.includes("120%")) {
    errors.push("BPMN_MODAL_FAIL: fullscreen class or zoom indicator missing");
  }

  // 4. Aegis Req 2: archival_reference_cards tab
  api.setStateForTest({ stream_filter: "archival_refs", lean4_modal_open: false, bpmn_modal_open: false });
  const refsHtml = api.renderPanelHtml();
  if (!refsHtml.includes("по описи, дело не открывалось") || !refsHtml.includes('data-provenance-basis="opisi_snippet_unopened"')) {
    errors.push("AEGIS_REQ2_OPIS_FAIL: missing 'по описи, дело не открывалось' in archival_reference_cards");
  }
  if (!/data-ref-layer="1884"[^>]*><div class="fy85-item-meta">[^<]*<strong>[^<]*№2640[^<]*<\/strong><span class="fy85-badge fy85-badge-bad">FLAG_UNVERIFIED<\/span>/.test(refsHtml)) {
    errors.push("AEGIS_REQ2_2640_FAIL: Act #2640 must be in 1884 reference layer with FLAG_UNVERIFIED");
  }

  // 5. Two-way /api/messages/* wiring check
  if (!jsCode.includes("/api/messages") || !jsCode.includes("/inbox?participant=") || !jsCode.includes("/ack")) {
    errors.push("MESSAGES_API_MISSING: /api/messages/{send,inbox,ack} integration incomplete");
  }

  // 6. Reglament 1811 gate check (desk bypass blocked for regular, allowed for secret)
  const deskBlocked = api.evaluateFrontierGate("minister_mps", "railway_chief", "предписание", "текущее", false, false, true);
  if (deskBlocked.verdict !== "blocked" || deskBlocked.block_reason !== "DESK_BYPASS_FORBIDDEN") {
    errors.push("GATE_DESK_BYPASS_FAIL: expected DESK_BYPASS_FORBIDDEN");
  }
  const secretAllowed = api.evaluateFrontierGate("minister_mps", "railway_chief", "предписание", "секретное", false, false, true);
  if (secretAllowed.verdict !== "delivered") {
    errors.push("GATE_SECRET_FASTTRACK_FAIL: secret dispatch should be allowed fast-track");
  }

  // 7. XSS escaping check
  const xssPayload = '<img src=x onerror="alert(1)">';
  const escaped = api.escapeHtml(xssPayload);
  if (escaped.includes("<img") || !escaped.includes("&lt;img")) {
    errors.push("XSS_UNESCAPED: escapeHtml failed to neutralize HTML tags");
  }

  // 7b. Live VPS Fix #1: Bearer token discovery from /app sessionStorage/localStorage + credentials: same-origin
  const authApi = loadPanelFromSource(jsCode, {
    sessionStorage: makeMemoryStorage({ frontierdoc_token: "Bearer vps_live_token_1885" }),
    localStorage: makeMemoryStorage({})
  });
  const hdrs = authApi.getAuthHeaders();
  if (hdrs.Authorization !== "Bearer vps_live_token_1885") {
    errors.push(`VPS_BEARER_TOKEN_FAIL: expected 'Bearer vps_live_token_1885', got '${hdrs.Authorization || ""}'`);
  }
  if (!jsCode.includes('credentials: "same-origin"')) {
    errors.push("VPS_CREDENTIALS_MISSING: fetch must include credentials: 'same-origin'");
  }

  // 7c. Live VPS Fix #2: Exact Hermes 13a6462 /api/sim/year1885/state keys + wrapped envelope + fallback provenance/receipt
  if (scenarioContract && Array.isArray(scenarioContract.events)) {
    const hermesApi = loadPanelFromSource(jsCode);
    const fakeStateSha = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855";
    const okHermes = hermesApi.hydrateFromServerPayload({
      schema_version: "imperial_year_1885_sim_v1",
      total_events: 241,
      delivered: 241,
      blocked: 0,
      cursor: 241,
      month: 12,
      months: { "1": 16, "2": 25, "3": 20, "4": 18, "5": 24, "6": 25, "7": 19, "8": 16, "9": 11, "10": 9, "11": 29, "12": 29 },
      events: scenarioContract.events,
      state_sha256: fakeStateSha
    });
    const hSt = hermesApi.getState();
    if (
      !okHermes ||
      hSt.mode !== "live_api" ||
      hSt.events.length !== 241 ||
      hSt.delivered_count !== 241 ||
      hSt.blocked_count !== 0 ||
      hSt.current_month !== 12 ||
      hSt.total_months !== 12 ||
      hSt.merkle_root !== fakeStateSha ||
      !hSt.lean4_receipt ||
      !String(hSt.lean4_receipt.spec_digest || hSt.lean4_receipt.spec_digest_sha256 || "").includes("a06c2be64f60")
    ) {
      errors.push(
        `HERMES_13A6462_STATE_FAIL: mode=${hSt.mode} len=${hSt.events.length} del=${hSt.delivered_count} blk=${hSt.blocked_count} mo=${hSt.current_month}/${hSt.total_months} sha=${hSt.merkle_root}`
      );
    }
    const hermesHtml = hermesApi.renderPanelHtml();
    if (!hermesHtml.includes("Сервер /api/sim/year1885 (241 актов)") || hermesHtml.includes("Офлайн-превью")) {
      errors.push("HERMES_13A6462_RENDER_FALLBACK: live 241-act payload must render live_api mode, not offline preview");
    }

    const envApi = loadPanelFromSource(jsCode);
    const okWrapped = envApi.hydrateFromServerPayload({
      ok: true,
      state: {
        current_month: 0,
        total_months: 12,
        acts: scenarioContract.events,
        summary: { delivered: 241, blocked: 0 }
      }
    });
    const envSt = envApi.getState();
    if (!okWrapped || envSt.mode !== "live_api" || envSt.events.length !== 241) {
      errors.push(`VPS_ENVELOPE_UNWRAP_FAIL: expected live_api with 241 events from wrapped state.acts, got mode=${envSt.mode} len=${envSt.events.length}`);
    }
  }

  // 7d. Live VPS Fix #3: Inline BPMN zoom controls MUST be visible when bpmn_modal_open === false
  api.setStateForTest({ stream_filter: "all", lean4_modal_open: false, bpmn_modal_open: false, bpmn_zoom: 100 });
  const defaultPanelHtml = api.renderPanelHtml();
  if (
    !defaultPanelHtml.includes('data-bpmn-inline="1"') ||
    !defaultPanelHtml.includes('data-action="bpmn-zoom-in"') ||
    !defaultPanelHtml.includes('data-action="bpmn-zoom-out"') ||
    !defaultPanelHtml.includes('data-action="bpmn-fullscreen"')
  ) {
    errors.push("VPS_INLINE_BPMN_ZOOM_HIDDEN: BPMN zoom controls must be visible directly in panel without opening modal");
  }
  const defaultPrimary = defaultPanelHtml.match(/data-primary-action="1"/g) || [];
  if (defaultPrimary.length === 0 || defaultPrimary.length > 5) {
    errors.push(`ACTION_BUDGET_DEFAULT: expected 1..5 primary actions with inline BPMN, got ${defaultPrimary.length}`);
  }

  // 8. ADR-010: витрина 1885 изолирована из /app и живёт в priv/historical_1885/.
  // Позитивная проверка: релоцированный showcase обязан подключать панель по изолированному пути.
  if (appHtml !== null && !appHtml.includes("/historical_1885/imperial_year_1885_panel_v0_2.js")) {
    errors.push("WIRING_SHOWCASE_MISSING: panel not wired in priv/historical_1885/showcase_1885.html");
  }
  // Fail-closed проверка: боевое ядро /app и его precache НЕ должны требовать legacy-панель 1885.
  if (coreAppHtml != null) {
    for (const legacy of ["/app/static/imperial_year_1885_panel_v0_2.js", "/historical_1885/imperial_year_1885_panel_v0_2.js"]) {
      if (coreAppHtml.includes(legacy)) {
        errors.push(`CORE_APP_LEGACY_1885_WIRED: ${legacy} must NOT be wired into priv/ui/app.html`);
      }
    }
  }
  if (coreSwJs != null && /imperial_year_1885_panel_v0_2\.js/.test(coreSwJs)) {
    errors.push("SW_LEGACY_1885_PRECACHE: 1885 panel must NOT be present in priv/ui/sw.js precache");
  }

  return errors;
}

function runSelfTest(jsCode, scenarioContract) {
  const mutations = [
    {
      name: "M1_DESIGN_BOX_SHADOW",
      run: () => verifySource(jsCode.replace(".fy85-root{", ".fy85-root{box-shadow:0 2px 8px #000000;"), scenarioContract, null, null)
    },
    {
      name: "M2_ACTION_BUDGET_OVERFLOW",
      run: () => verifySource(jsCode.replace("Сбросить</button>", 'Сбросить</button><button type=\\"button\\" data-primary-action=\\"1\\">Лишнее действие 6</button>'), scenarioContract, null, null)
    },
    {
      name: "M3_DROP_LEAN4_THEOREM_8",
      run: () => verifySource(jsCode.replace("strict_year1885_pszri_bounds", "removed_theorem_8"), scenarioContract, null, null)
    },
    {
      name: "M4_DROP_3055_EXCERPT_ONLY",
      run: () => verifySource(jsCode.replace('var EXCERPT_3055_TAG = "excerpt_only";', 'var EXCERPT_3055_TAG = "full_text";'), scenarioContract, null, null)
    },
    {
      name: "M5_DROP_UNVERIFIED_OPIS_CAPTION",
      run: () => verifySource(jsCode.replace('escapeHtml(cardUiLabel)', '"проверено"').replace('var UNVERIFIED_OPIS_CAPTION = "по описи, дело не открывалось";', 'var UNVERIFIED_OPIS_CAPTION = "проверено";'), scenarioContract, null, null)
    },
    {
      name: "M6_DROP_2640_FLAG_UNVERIFIED",
      run: () => verifySource(jsCode.replaceAll("FLAG_UNVERIFIED", "VERIFIED_1885"), scenarioContract, null, null)
    },
    {
      name: "M7_BREAK_BPMN_ZOOM_CLAMP",
      run: () => verifySource(jsCode.replace("var BPMN_ZOOM_MAX = 300;", "var BPMN_ZOOM_MAX = 900;"), scenarioContract, null, null)
    },
    {
      name: "M8_BREAK_XSS_ESCAPE",
      run: () => verifySource(jsCode.replace('.replace(/</g, "&lt;")', '.replace(/zzz/g, "zzz")'), scenarioContract, null, null)
    },
    {
      name: "M9_DROP_R6_PROVENANCE_BASIS",
      run: () => verifySource(jsCode.replace('data-provenance-basis=\\"" + escapeHtml(basis)', 'data-provenance-basis=\\"broken"'), scenarioContract, null, null)
    },
    {
      name: "M10_BREAK_SESSION_BEARER_TOKEN",
      run: () => verifySource(jsCode.replace("var fromSession = readTokenFromStorage(global.sessionStorage);", 'var fromSession = "";'), scenarioContract, null, null)
    },
    {
      name: "M11_BREAK_NESTED_STATE_UNWRAP",
      run: () => verifySource(jsCode.replace("if (payload.state && typeof payload.state === \"object\" && !Array.isArray(payload.state)) return payload.state;", "/* broken unwrap */"), scenarioContract, null, null)
    },
    {
      name: "M12_HIDE_INLINE_BPMN_ZOOM",
      run: () => verifySource(jsCode.replace("verdictHtml +\n        renderInlineBpmnBlockHtml(selected)", "verdictHtml"), scenarioContract, null, null)
    },
    {
      name: "M13_BREAK_STATE_SHA256_KEY",
      run: () => verifySource(jsCode.replace("root.state_sha256 || payload.state_sha256 || ", ""), scenarioContract, null, null)
    }
  ];

  let redOk = 0;
  for (const m of mutations) {
    const errs = m.run();
    if (errs.length > 0) {
      redOk++;
      console.log(`  [RED_OK] ${m.name} -> caught ${errs[0]}`);
    } else {
      console.error(`  [RED_FAIL] ${m.name} -> mutation NOT caught!`);
    }
  }
  if (redOk !== mutations.length) {
    throw new Error(`Self-test failed: ${redOk}/${mutations.length} RED_OK`);
  }
  console.log(`self-test: ${redOk}/${mutations.length} RED_OK`);
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const root = path.resolve(args.repoRoot);
  const panelPath = path.join(root, "priv/historical_1885/imperial_year_1885_panel_v0_2.js");
  const appPath = path.join(root, "priv/ui/app.html");
  const swPath = path.join(root, "priv/ui/sw.js");
  const scenarioFile = args.scenarioPath
    ? path.resolve(args.scenarioPath)
    : path.join(root, "contracts/imperial_year_1885_scenario_v1.json");

  const jsCode = fs.readFileSync(panelPath, "utf-8");
  const showcasePath = path.join(root, "priv/historical_1885/showcase_1885.html");
  const appHtml = fs.existsSync(showcasePath) ? fs.readFileSync(showcasePath, "utf-8") : null;
  const swJs = fs.existsSync(swPath) ? fs.readFileSync(swPath, "utf-8") : null;
  const coreAppHtml = fs.existsSync(appPath) ? fs.readFileSync(appPath, "utf-8") : null;
  let scenarioContract = fs.existsSync(scenarioFile) ? JSON.parse(fs.readFileSync(scenarioFile, "utf-8")) : null;
  // ADR-010: Structural metadata (19 MPS / 222 other, months) comes from the canonical contract,
  // while display provenance for the 1885 showcase comes from the isolated historical corpus.
  // Overlay only provenance: drop drifted excerpt_basis values so the panel applies its
  // authoritative Aegis #893 fallback for Act #3055 (ocr_header_939_chars + 939-char label).
  const historicalCorpusPath = path.join(root, "priv/historical_1885/imperial_year_1885_scenario_v1.json");
  if (scenarioContract && Array.isArray(scenarioContract.events) && fs.existsSync(historicalCorpusPath)) {
    const historical = JSON.parse(fs.readFileSync(historicalCorpusPath, "utf-8"));
    const provenanceByNum = new Map(
      (Array.isArray(historical.acts) ? historical.acts : []).map((a) => [Number(a.pszri_number), a])
    );
    scenarioContract = {
      ...scenarioContract,
      events: scenarioContract.events.map((e) => {
        const hist = provenanceByNum.get(Number(e.pszri_number));
        if (!hist) return e;
        if (Object.hasOwn(hist, "excerpt_basis")) return { ...e, excerpt_basis: hist.excerpt_basis };
        const copy = { ...e };
        delete copy.excerpt_basis;
        return copy;
      }),
    };
  }

  const errs = verifySource(jsCode, scenarioContract, appHtml, swJs, coreAppHtml, swJs);
  if (errs.length > 0) {
    console.error("GREEN check FAILED:", errs);
    process.exit(1);
  }
  const evLabel = scenarioContract ? `${scenarioContract.events.length} authentic acts (19 MPS + 222 other)` : "offline authentic seed";
  console.log(`DEV_V0_1_0_YEAR1885_UI_V1_1_1_R3_VERIFY_PASS: ${evLabel}, 8/8 Lean 4, Aegis #893 rules (3055 excerpt_only + RGIA/TsGIA opis + 2640->1884 FLAG_UNVERIFIED), /api/messages, BPMN 40-300% fullscreen, <=5 actions, DESIGN.md clean.`);

  if (args.selfTest) {
    runSelfTest(jsCode, scenarioContract);
  }
}

main();
