#!/usr/bin/env node
// Рантайм-проверка семантики маркера data-context-source моста S-01.
//
// Исторический дефект item 7 (Orca №757): inline-IIFE в app.html выполнялся при
// разборе документа раньше defer-скрипта s01_context_bridge.js, мост ещё не был
// определён, и ранний выход оставлял страницу без маркера навсегда.
//
// ADR-010 / r2.1 core-only: inline-bootstrap и defer-скрипт моста намеренно
// удалены из боевого /app. Поэтому тест теперь:
//   1) fail-closed проверяет, что legacy-хуки НЕ подключены к app.html/sw.js;
//   2) всё ещё прогоняет семантику порядка загрузки изолированно: исторический
//      bootstrap-фикстура выполняется ДО исходника моста, затем DOMContentLoaded,
//      load и таймеры. Ожидание: маркер выставлен и перехват карточки установлен.

import fs from "node:fs";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import path from "node:path";
import vm from "node:vm";

const repoRoot = process.argv.includes("--repo-root")
  ? path.resolve(process.argv[process.argv.indexOf("--repo-root") + 1])
  : process.cwd();

const appHtml = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/app.html"), "utf8");
const swJs = fs.readFileSync(uiAssetPath(repoRoot, "priv/ui/sw.js"), "utf8");
const bridgePath = uiAssetPath(repoRoot, "priv/ui/s01_context_bridge.js");
const bridgeSrc = fs.readFileSync(bridgePath, "utf8");

// ADR-010/r2.1: боевое ядро /app НЕ должно требовать легаси-мост S-01.
for (const legacy of ["FrontierS01ContextBridge", "s01_context_bridge.js"]) {
  if (appHtml.includes(legacy)) {
    console.error(`FAIL: legacy S-01 hook '${legacy}' must NOT be wired into priv/ui/app.html`);
    process.exit(1);
  }
  if (swJs.includes(legacy)) {
    console.error(`FAIL: legacy S-01 hook '${legacy}' must NOT be present in priv/ui/sw.js`);
    process.exit(1);
  }
}
for (const core of ["s01_document_card_preview.js", "s16_process_graph_panel.js", "app_core.js"]) {
  if (!appHtml.includes(`/app/static/${core}`)) {
    console.error(`FAIL: core script ${core} missing from priv/ui/app.html`);
    process.exit(1);
  }
}
if (!fs.existsSync(bridgePath)) {
  console.error("FAIL: legacy S-01 bridge asset missing (needed for isolated semantics check)");
  process.exit(1);
}

// Историческая bootstrap-фикстура (удалена из app.html по ADR-010): проверяем
// ровно ту семантику, из-за которой был дефект №757 — обработчикregistration
// ставится до загрузки моста, но использует его только в DOMContentLoaded.
const historicalBootstrap = `
document.addEventListener("DOMContentLoaded", function () {
  var bridge = window.FrontierS01ContextBridge;
  if (!bridge || typeof bridge.resolveParentContext !== "function" ||
      typeof bridge.applyContextMarker !== "function") return;
  var rootEl = document.getElementById("app") || document.body;
  function applyFor(doc) {
    return bridge.resolveParentContext(doc || {}, [], { baseUrl: "" })
      .then(function (resolved) {
        bridge.applyContextMarker(rootEl, resolved);
        return rootEl.getAttribute("data-context-source");
      })
      .catch(function () { return null; });
  }
  function hookCard() {
    var card = window.FrontierDocCardV651;
    if (!card || typeof card.openDocumentById !== "function" || card.__s01Hooked) return;
    var original = card.openDocumentById;
    card.__s01Hooked = true;
    card.openDocumentById = function (docId) {
      var result = original.apply(this, arguments);
      applyFor({ doc_id: docId });
      return result;
    };
  }
  hookCard();
  applyFor(null);
  setTimeout(hookCard, 1200);
});
`;

// --- минимальный DOM ---
const attrs = new Map();
const rootEl = {
  setAttribute: (k, v) => attrs.set(k, String(v)),
  getAttribute: (k) => (attrs.has(k) ? attrs.get(k) : null),
};
const listeners = { DOMContentLoaded: [], load: [], online: [], offline: [] };
const timers = [];
const card = {
  openDocumentById(docId) { this.__lastDocId = docId; return docId; },
};
const sandbox = {
  console,
  Math,
  JSON,
  setTimeout: (fn, ms) => { timers.push({ fn, ms }); return timers.length; },
  clearTimeout: () => {},
  navigator: { onLine: true },
  fetch: async () => ({ ok: true, json: async () => ({ documents: [] }) }),
  document: {
    readyState: "loading",
    getElementById: (id) => (id === "app" ? rootEl : null),
    body: rootEl,
    addEventListener: (ev, fn) => { (listeners[ev] ||= []).push(fn); },
    querySelector: () => null,
  },
};
sandbox.addEventListener = (ev, fn) => { (listeners[ev] ||= []).push(fn); };
sandbox.window = sandbox;
sandbox.globalThis = sandbox;
sandbox.FrontierDocCardV651 = card;
vm.createContext(sandbox);

// 1) исторический inline-bootstrap — как при разборе документа (моста ЕЩЁ нет)
vm.runInContext(historicalBootstrap, sandbox);
// 2) defer-источник моста — как после разбора
vm.runInContext(bridgeSrc, sandbox);

// 3) события и таймеры
sandbox.document.readyState = "complete";
for (const fn of listeners.DOMContentLoaded) fn();
for (const fn of listeners.load) fn();
let guard = 0;
while (timers.length && guard < 500) {
  const t = timers.shift();
  t.fn();
  guard++;
}
// дать промисам разрешиться
await new Promise((r) => setImmediate(r));
for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r));
while (timers.length && guard < 1000) { const t = timers.shift(); t.fn(); guard++; }
await new Promise((r) => setImmediate(r));

const source = rootEl.getAttribute("data-context-source");
const reason = rootEl.getAttribute("data-context-fallback-reason");
const hooked = card.__s01Hooked === true;

if (!source) {
  console.error("FAIL: data-context-source не выставлен после загрузки");
  console.error("  attrs:", [...attrs.entries()]);
  process.exit(1);
}
if (!hooked) {
  console.error("FAIL: перехват FrontierDocCardV651.openDocumentById не установлен");
  process.exit(1);
}
console.log(
  `V66_3_3_APP_RUNTIME_MARKER_PASS source=${source} reason=${reason || "-"} hooked=${hooked} timers=${guard}`
);
