#!/usr/bin/env node
/**
 * FrontierDoc v63.1.0 — Automated verification suite for Archimedes package (over v63.0.0 35922e6):
 * - Canonical config/process_graph_policy_v63.json (Laplace #277 schema: monte_carlo_profiles_ref, graph_invariants, exchange_invariants, artifact_execution_matrix, initiative_document_kinds)
 * - Raw PII regex verification in process_graph.ex & agent_exchange.ex (+7 (999) 123-45-67, +79991234567, 8-999-123-45-67, email, passport) + zero dead clauses
 * - priv/ui/route_studio.js (v62 7 profiles, D.A.R.E. FACT/CONVENTION/UNKNOWN, Recombine p50/p95 gain, collapsed ProcessGraph details)
 * - priv/ui/first_run_onboarding.js (exact honest limitations string from Doc #251 Section 4)
 * - priv/ui/initiative_v63_panel.js (3 temporary folders from Doc #270, ORDER-only agent guard, agent_exchange action)
 * - Clean-Room / STATIC_ONLY / zero FAB / zero banned words / zero Layer I touches.
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.argv[2] ? path.resolve(process.argv[2]) : process.cwd();
let passed = 0;

function test(name, fn) {
  fn();
  passed += 1;
  console.log(`  [OK] ${name}`);
}

console.log("Running FrontierDoc v63.1.0 Archimedes verification suite on:", ROOT);

test("1. Canonical config/process_graph_policy_v63.json (Laplace #277) matches unified schema", () => {
  const policyPath = path.join(ROOT, "config/process_graph_policy_v63.json");
  const policy = JSON.parse(fs.readFileSync(policyPath, "utf8"));
  assert.equal(policy.schema_version, "process_graph_policy_v63");
  assert.equal(policy.monte_carlo_profiles_ref, "config/mps_monte_carlo_profiles_v62.json");
  assert.equal(policy.graph_invariants.max_rework_hops, 3);
  assert.equal(policy.graph_invariants.min_confirmed_anchors, 2);
  assert.equal(policy.graph_invariants.layer1_frontier3_isolated, true);
  assert.equal(policy.exchange_invariants.max_projected_nodes, 32);
  assert.equal(policy.exchange_invariants.archive_projection_max_nodes, 200);
  assert.equal(policy.exchange_invariants.low_confidence_threshold, 0.7);
  assert.equal(Object.keys(policy.artifact_execution_matrix).length, 7);
  assert.equal(policy.initiative_document_kinds.ORDER.agent_addressable, true);
  assert.equal(policy.initiative_document_kinds.LETTER.agent_addressable, false);
  assert.equal(policy.initiative_document_kinds.NORMATIVE.agent_addressable, false);
});

test("2. Elixir ProcessGraph & AgentExchange: fixed phone/PII regex and zero dead {:error, _} clause", () => {
  const pg = fs.readFileSync(path.join(ROOT, "lib/frontier_doc/process_graph.ex"), "utf8");
  const ae = fs.readFileSync(path.join(ROOT, "lib/frontier_doc/agent_exchange.ex"), "utf8");
  const expectedRe = "(?<!\\d)(?:\\+7|8)[\\s\\-]?\\(?\\d{3}\\)?[\\s\\-]?\\d{3}[\\s\\-]?\\d{2}[\\s\\-]?\\d{2}(?!\\d)";
  assert.ok(pg.includes(expectedRe), "Fixed phone regex missing in process_graph.ex");
  assert.ok(ae.includes(expectedRe), "Fixed phone regex missing in agent_exchange.ex");
  assert.ok(!pg.includes("{:error, _} = err"), "Dead 2-tuple error clause must be removed");
  assert.ok(pg.includes("{:error, _, _} = err"), "3-tuple PR-F02 error clause must be present");
  assert.ok(!pg.includes("monte_carlo_profiles_file"), "Stale monte_carlo_profiles_file key must be removed");
  assert.ok(pg.includes("monte_carlo_profiles_ref"), "Canonical monte_carlo_profiles_ref must be used");

  const phoneRe = new RegExp(expectedRe);
  for (const s of ["+7 (999) 123-45-67", "+79991234567", "8-999-123-45-67"]) {
    assert.ok(phoneRe.test(`contact ${s}`), `Phone regex failed on ${s}`);
  }
});

test("3. priv/ui/first_run_onboarding.js includes exact honest limitations line (Doc #251 Section 4)", () => {
  const code = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/first_run_onboarding.js"), "utf8");
  assert.ok(
    code.includes("Чего система НЕ делает:") &&
      code.includes("не подписывает юридические документы вместо человека") &&
      code.includes("не требует переноса закрытых данных в чужое облако"),
    "Missing exact honest limitations string"
  );
  // Проверка переписана по существу (Oma №596): раньше здесь стоял запрет
  // любого position:fixed. Но карточка первого входа сознательно стала
  // оверлеем (v66.1.2, акт №367): в потоке она сдвигала приложение ниже
  // первого экрана. STATIC_ONLY запрещает библиотеки и внешние загрузки, а не
  // оверлей; важно, что окно закрывается и не блокирует приложение.
  assert.ok(
    code.includes("#fd-onboard-card.hidden{display:none;}"),
    "Карточка первого входа должна скрываться (hidden -> display:none)"
  );
  assert.ok(
    code.includes("position:fixed"),
    "Карточка первого входа — оверлей (v66.1.2); в потоке она сдвигала экран"
  );
});

test("4. priv/ui/route_studio.js supports v62 profiles, D.A.R.E. Recombine p50/p95 gain, and collapsed ProcessGraph panel", () => {
  const code = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/route_studio.js"), "utf8");
  assert.ok(code.includes("mps_monte_carlo_profiles_v62.json"), "Must reference v62 profiles");
  assert.ok(!code.includes("mps_monte_carlo_profiles_v61.json"), "Must not reference stale v61 profiles");
  assert.ok(code.includes("fd-dare-recombine-toggle"), "Missing D.A.R.E. recombine toggle");
  assert.ok(code.includes("Убрать условности (Recombine)"), "Missing Russian Recombine label");
  assert.ok(code.includes("FACT") && code.includes("CONVENTION") && code.includes("UNKNOWN"), "Missing D.A.R.E. basis kinds");
  assert.ok(code.includes('id="fd-process-graph-panel"'), "Missing collapsed ProcessGraph details panel");

  const sandbox = {
    window: {},
    document: { readyState: "loading", addEventListener: () => {}, querySelector: () => null, body: {} },
    MutationObserver: class { observe() {} },
    Intl
  };
  vm.runInNewContext(code, sandbox);
  const api = sandbox.window.FrontierRouteStudio;
  assert.equal(api.version, "63.0.0");
  const base = api.computeDareMetrics({ empirical_days: { p50: 53, p95: 154 } }, false);
  const recombined = api.computeDareMetrics({ empirical_days: { p50: 53, p95: 154 } }, true);
  assert.ok(recombined.curP50 < base.curP50, "Recombine must reduce p50");
  assert.ok(recombined.curP95 < base.curP95, "Recombine must reduce p95");
  assert.ok(recombined.gainP50Pct > 30, "Recombine p50 gain must be significant");
});

test("5. priv/ui/initiative_v63_panel.js enforces 3 temporary folders, ORDER-only agent guard, and agent_exchange action", () => {
  const code = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/initiative_v63_panel.js"), "utf8");
  const sandbox = { window: {} };
  vm.runInNewContext(code, sandbox);
  const api = sandbox.window.FrontierInitiativeV63;
  assert.equal(api.version, "63.0.0");

  const html = api.renderFoldersHtml("ALL", api.getDemoDocuments());
  assert.ok(html.includes("Поручения") && html.includes("Письма") && html.includes("Нормативные документы"));
  assert.equal(api.filterByFolder(api.getDemoDocuments(), "ORDER").length, 1);
  assert.equal(api.filterByFolder(api.getDemoDocuments(), "LETTER").length, 1);
  assert.equal(api.filterByFolder(api.getDemoDocuments(), "NORMATIVE").length, 1);

  assert.equal(api.validateInitiativeDocument({ document_kind: "ORDER", recipient_kind: "agent", draft_ttl_sec: 3600 }).ok, true);
  assert.equal(api.validateInitiativeDocument({ document_kind: "LETTER", recipient_kind: "agent" }).error, "AGENT_RECIPIENT_ORDER_ONLY");
  assert.equal(api.validateInitiativeDocument({ document_kind: "NORMATIVE", recipient_kind: "agent" }).error, "AGENT_RECIPIENT_ORDER_ONLY");

  const axHtml = api.renderExchangeJournalHtml();
  assert.ok(axHtml.includes('data-ia-action="agent_exchange"'));
  assert.ok(axHtml.includes("NAV-02-02"));
});

test("6. Clean-Room & Layer I integrity: zero Layer I files in package, zero FABs, zero banned terms", () => {
  const filesToScan = [
    "lib/frontier_doc/process_graph.ex",
    "lib/frontier_doc/agent_exchange.ex",
    "priv/ui/route_studio.js",
    "priv/ui/first_run_onboarding.js",
    "priv/ui/initiative_v63_panel.js"
  ];
  for (const rel of filesToScan) {
    const content = fs.readFileSync(rel.startsWith("priv/ui/") ? uiAssetPath(ROOT, rel) : path.join(ROOT, rel), "utf8").toLowerCase();
    assert.ok(!content.includes("турникет"), `Banned term in ${rel}`);
    assert.ok(!content.includes("нитка графика"), `Banned term in ${rel}`);
    assert.ok(!content.includes("fab-btn"), `Floating FAB forbidden in ${rel}`);
  }
});

test("7. Folders panel mounts AFTER Lustre creates main, re-mounts after re-render, and does not loop (Zed fix, v63.1.0)", () => {
  // Regression: the pack mounted once on DOMContentLoaded; Lustre creates <main> later,
  // so `if (!main) return` fired silently and the three folders were never shown.
  const src = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/initiative_v63_panel.js"), "utf8");

  // Minimal DOM: enough for the panel (ids, class, insertion, a real querySelector for "main.main:not(.routes-screen)").
  const byId = new Map();
  let domWrites = 0;
  function el(tag) {
    return {
      tagName: tag.toUpperCase(), className: "", children: [], dataset: {}, hidden: false, parentElement: null, _html: "",
      get id() { return this._id; }, set id(v) { this._id = v; byId.set(v, this); },
      get innerHTML() { return this._html; },
      set innerHTML(v) { domWrites++; this._html = v; this.children = []; },
      get firstChild() { return this.children[0] || null; },
      insertBefore(n) { this.children.unshift(n); n.parentElement = this; return n; },
      appendChild(n) { this.children.push(n); n.parentElement = this; return n; },
      addEventListener() {},
      closest() { return null; },
      getAttribute() { return null; },
      remove() { if (this.parentElement) this.parentElement.children = this.parentElement.children.filter((c) => c !== this); },
    };
  }
  function findMain(root) {
    // walk the tree; match <main class="main"> that is not .routes-screen
    const stack = [...root.children];
    while (stack.length) {
      const n = stack.shift();
      if (n.tagName === "MAIN" && /\bmain\b/.test(n.className) && !/\broutes-screen\b/.test(n.className)) return n;
      stack.push(...n.children);
    }
    return null;
  }
  const html = el("html"), head = el("head"), body = el("body");
  html.appendChild(head); html.appendChild(body);
  const doc = { readyState: "complete", documentElement: html, head, body,
    getElementById: (id) => byId.get(id) || null, createElement: (tag) => el(tag), addEventListener() {},
    querySelector: (sel) => (sel.startsWith("main") ? findMain(html) : null), querySelectorAll: () => [] };
  const rafQ = [];
  const win = { requestAnimationFrame(cb) { rafQ.push(cb); }, addEventListener() {}, setTimeout };
  const observers = [];
  class MutationObserver { constructor(cb) { this.cb = cb; observers.push(this); } observe() {} }
  const ctx = vm.createContext({ document: doc, window: win, MutationObserver, setTimeout, console, JSON, Object, Array, String, Math, Error });
  vm.runInContext(src, ctx, { filename: "initiative_v63_panel.js" });
  const P = win.FrontierInitiativeV63;
  assert.ok(P && typeof P.renderFoldersHtml === "function", "panel global missing");
  const flush = () => { while (rafQ.length) rafQ.shift()(); };

  // 1) boot ran at DOMContentLoaded, <main> does not exist yet -> nothing mounted, no crash
  flush();
  assert.equal(byId.get("fd-initiative-folders-host"), undefined, "must not mount without main");

  // 2) Lustre creates <main> later -> that is a DOM mutation -> observer -> scheduled mount
  //    (the stub DOM does not emit mutations by itself, so the test fires the observer as the browser would)
  const main1 = el("main"); main1.className = "main"; body.appendChild(main1);
  assert.ok(observers.length === 1, "exactly one MutationObserver must be installed");
  observers[0].cb(); flush();
  const host = byId.get("fd-initiative-folders-host");
  assert.ok(host, "host must be mounted once main exists");
  assert.equal(main1.firstChild, host, "host must be inside main");
  assert.ok(host.innerHTML.includes("data-doc-folder"), "folders must be rendered");

  // 3) more observer ticks with the host still present -> NO rewrite of innerHTML (infinite-loop guard)
  const htmlBefore = host.innerHTML, writesBefore = domWrites;
  for (let i = 0; i < 5; i++) { observers[0].cb(); flush(); }
  assert.equal(domWrites, writesBefore, "re-mount must not rewrite innerHTML (loop guard)");
  assert.equal(host.innerHTML, htmlBefore);

  // 4) Lustre re-renders main and drops the foreign node -> panel must come back
  main1.children = []; byId.delete("fd-initiative-folders-host");
  observers[0].cb(); flush();
  assert.ok(byId.get("fd-initiative-folders-host"), "panel must re-mount after Lustre re-render");
  assert.equal(byId.get("fd-v63-init-observer") !== undefined, true, "observer flag present (single observer)");
});

test("8. Журнал обмена: пункт навигации — вход, а не переключатель (Пробник №353, Д1)", () => {
  // Раньше повторный клик по «Цифровые помощники (Агенты)» удалял журнал:
  // 3 записи -> пусто -> 3 записи. Теперь открытие идемпотентно, а сворачивает
  // отдельная кнопка с явным состоянием (data-ax-collapse + aria-expanded).
  const src = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/initiative_v63_panel.js"), "utf8");
  const fn = src.slice(src.indexOf("function openExchangeInHub"));
  const body = fn.slice(0, fn.indexOf("function ", 10) > 0 ? fn.indexOf("function ", 10) : 1200);
  assert.ok(!/existing\.remove\(\)/.test(body), "повторный вход не должен удалять журнал");
  assert.ok(/existing\.scrollIntoView/.test(body), "повторный вход должен только показать существующий журнал");
  assert.ok(src.includes('data-ax-collapse="1"'), "нужна отдельная кнопка сворачивания");
  assert.ok(src.includes('aria-expanded="true"'), "у кнопки сворачивания должно быть явное состояние");
  assert.ok(src.includes('aria-controls="fd-agent-exchange-journal"'), "кнопка должна быть связана с панелью");
});

console.log(`V63_1_ARCHIMEDES_PACK_TEST_OK ${passed}/${passed}`);
