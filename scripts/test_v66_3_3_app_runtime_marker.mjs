#!/usr/bin/env node
// Рантайм-проверка авто-маркера data-context-source в priv/ui/app.html.
//
// Зачем не статика: 14-й контур проверяет наличие <script src>, символы и строку
// маркера, но НЕ поведение. Дефект item 7 (Orca №757) прошёл статику: inline-IIFE
// выполняется при разборе документа раньше defer-скриптов, мост ещё не определён,
// ранний выход оставлял страницу без маркера навсегда.
//
// Этот тест воспроизводит СЕМАНТИКУ ПОРЯДКА ЗАГРУЗКИ детерминированно, без браузера:
//   1) выполняются inline-скрипты (как при разборе документа);
//   2) затем — defer-скрипты (как после разбора);
//   3) затем события DOMContentLoaded/load и очередь таймеров.
// Ожидание: маркер выставлен и перехват карточки установлен.

import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const repoRoot = process.argv.includes("--repo-root")
  ? path.resolve(process.argv[process.argv.indexOf("--repo-root") + 1])
  : process.cwd();

const appHtml = fs.readFileSync(path.join(repoRoot, "priv/ui/app.html"), "utf8");
const bridgeSrc = fs.readFileSync(path.join(repoRoot, "priv/ui/s01_context_bridge.js"), "utf8");

// --- разбор app.html: inline и defer скрипты ---
const scriptRe = /<script\b([^>]*)>([\s\S]*?)<\/script>/gi;
const inline = [];
const deferSrc = [];
let m;
while ((m = scriptRe.exec(appHtml)) !== null) {
  const attrs = m[1] || "";
  const body = m[2] || "";
  const srcMatch = /src="([^"]+)"/.exec(attrs);
  if (srcMatch) {
    if (/\bdefer\b/.test(attrs) && srcMatch[1].includes("s01_context_bridge.js")) {
      deferSrc.push(bridgeSrc);
    }
    continue;
  }
  if (/FrontierS01ContextBridge/.test(body)) inline.push(body);
}
if (inline.length !== 1) {
  console.error(`FAIL: ожидался ровно 1 inline-bootstrap, найдено ${inline.length}`);
  process.exit(1);
}
if (deferSrc.length !== 1) {
  console.error("FAIL: не найден defer-скрипт s01_context_bridge.js");
  process.exit(1);
}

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

// 1) inline — как при разборе документа (моста ЕЩЁ нет)
vm.runInContext(inline[0], sandbox);
// 2) defer — как после разбора
vm.runInContext(deferSrc[0], sandbox);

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
