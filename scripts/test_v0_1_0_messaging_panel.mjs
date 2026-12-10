#!/usr/bin/env node
/**
 * FrontierDoc v0.1.0 — self-test панели «Написать / Входящие» (задача №894).
 * Без сети: фейковый fetch + минимальный DOM. Проверяет JSON-контракт Hermes
 * (№889), fail-closed на чужих статусах, ≤5 действий и авто-mount после DOMContentLoaded.
 *
 * Usage: node scripts/test_v0_1_0_messaging_panel.mjs [--repo-root .] [--self-test]
 */
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { uiAssetPath } from "./ui_asset_resolver.mjs";

const args = process.argv.slice(2);
const rootIdx = args.indexOf("--repo-root");
const repoRoot = path.resolve(rootIdx >= 0 ? args[rootIdx + 1] || "." : ".");
const jsPath = uiAssetPath(repoRoot, "priv/ui/messaging_panel_v0_1_0.js");
const code = fs.readFileSync(jsPath, "utf8");

let passed = 0;
const failures = [];
function check(name, fn) {
  try {
    const r = fn();
    if (r && typeof r.then === "function") return r.then(() => { passed++; }, (e) => failures.push(`${name}: ${e.message}`));
    passed++;
  } catch (e) {
    failures.push(`${name}: ${e.message}`);
  }
}
function eq(actual, expected, label) {
  if (actual !== expected) throw new Error(`${label}: expected ${JSON.stringify(expected)}, got ${JSON.stringify(actual)}`);
}
function ok(cond, label) { if (!cond) throw new Error(label); }

function makeFetch(responses) {
  const calls = [];
  const fn = (url, opts) => {
    calls.push({ url, opts });
    const key = Object.keys(responses).find((k) => url.split("?")[0] === k);
    if (!key) return Promise.resolve({ status: 404, json: () => Promise.resolve({}) });
    const r = responses[key];
    return Promise.resolve({ status: r.status, json: () => Promise.resolve(r.body) });
  };
  fn.calls = calls;
  return fn;
}

class FakeNode {
  constructor(doc, tag) {
    this.doc = doc;
    this.tagName = String(tag).toUpperCase();
    this.children = [];
    this.attrs = {};
    this.className = "";
    this.textContent = "";
    this.value = "";
    this.placeholder = "";
    this.type = "";
    this.listeners = {};
    this.parentNode = null;
  }
  setAttribute(k, v) { this.attrs[k] = String(v); }
  appendChild(n) { n.parentNode = this; this.children.push(n); this.doc._register(n); return n; }
  removeChild(n) {
    const i = this.children.indexOf(n);
    if (i >= 0) this.children.splice(i, 1);
    n.parentNode = null;
    return n;
  }
  addEventListener(t, cb) { (this.listeners[t] ||= []).push(cb); }
  get firstChild() { return this.children[0] || null; }
  click() { (this.listeners.click || []).forEach((cb) => cb({ preventDefault() {} })); }
  dispatch(t, ev) { (this.listeners[t] || []).forEach((cb) => cb(ev || { preventDefault() {} })); }
}

function makeDocument(readyState = "complete") {
  const doc = {
    readyState,
    dataset: { participant: "" },
    nodes: [],
    listeners: {},
    createElement(tag) { return new FakeNode(doc, tag); },
    _register(n) { this.nodes.push(n); },
    querySelector(sel) {
      if (sel === "[data-messaging-panel]") return this.nodes.find((n) => n.attrs["data-messaging-panel"]) || null;
      return null;
    },
    getElementById() { return null; },
    addEventListener(t, cb) { (this.listeners[t] ||= []).push(cb); },
    _fire(t, ev) { (this.listeners[t] || []).forEach((cb) => cb(ev)); },
    documentElement: { dataset: {} },
  };
  doc.body = new FakeNode(doc, "body");
  return doc;
}

function timers() {
  const t = { intervals: 0, cleared: 0, callbacks: [] };
  t.setInterval = (cb) => { t.intervals++; t.callbacks.push(cb); return t.callbacks.length; };
  t.clearInterval = () => { t.cleared++; };
  return t;
}

function loadBrowser(doc, fetchImpl) {
  const sandbox = {
    document: doc,
    fetch: fetchImpl,
    console: { warn() {} },
    setInterval: timers().setInterval,
    clearInterval: timers().clearInterval,
    localStorage: { getItem: () => null },
  };
  vm.runInNewContext(code, sandbox, { filename: "messaging_panel_v0_1_0.js" });
  return sandbox;
}

function loadNode() {
  const t = timers();
  const sandbox = { module: { exports: {} }, console, setInterval: t.setInterval, clearInterval: t.clearInterval };
  vm.runInNewContext(code, sandbox, { filename: "messaging_panel_v0_1_0.js" });
  const api = sandbox.module.exports;
  api.__timers = t;
  return api;
}

const api = loadNode();

await check("payload shape", () => {
  const p = api.buildSendPayload("A", "B", "S", "BODY");
  eq(JSON.stringify(p), JSON.stringify({ from: "A", to: "B", subject: "S", body: "BODY", attachments: [] }), "payload");
});

await check("send 201 и x-participant", async () => {
  const f = makeFetch({ "https://x/api/messages/send": { status: 201, body: { id: "m1" } } });
  const r = await api.sendMessage({ fetchImpl: f, baseUrl: "https://x/", from: "A", to: "B", subject: "S", body: "T" });
  eq(r.id, "m1", "body");
  eq(f.calls.length, 1, "calls");
  const c = f.calls[0];
  eq(c.url, "https://x/api/messages/send", "url");
  eq(c.opts.method, "POST", "method");
  eq(c.opts.headers["x-participant"], "A", "header");
  eq(c.opts.headers["Content-Type"], "application/json", "content-type");
  eq(JSON.parse(c.opts.body).from, "A", "body.from");
});

await check("send fail-closed на 200", async () => {
  const f = makeFetch({ "/api/messages/send": { status: 200, body: {} } });
  let err = "";
  try { await api.sendMessage({ fetchImpl: f, from: "A", to: "B" }); } catch (e) { err = e.message; }
  eq(err, "SEND_STATUS_200", "reject");
});

await check("send требует from/to", async () => {
  let err = "";
  try { await api.sendMessage({ fetchImpl: makeFetch({}), from: "", to: "" }); } catch (e) { err = e.message; }
  eq(err, "FROM_TO_REQUIRED", "reject");
});

await check("inbox query encoding и cursor", async () => {
  const f = makeFetch({ "/api/messages/inbox": { status: 200, body: { cursor: "c7", messages: [] } } });
  const r = await api.fetchInbox({ fetchImpl: f, baseUrl: "", participant: "Иван Петров", direction: "all", since: "c6" });
  eq(r.cursor, "c7", "cursor");
  eq(f.calls[0].url, "/api/messages/inbox?participant=%D0%98%D0%B2%D0%B0%D0%BD%20%D0%9F%D0%B5%D1%82%D1%80%D0%BE%D0%B2&direction=all&since=c6", "exact inbox URL");
  eq(f.calls[0].opts.method, "GET", "inbox method");
  ok(f.calls[0].url.includes("participant=%D0%98%D0%B2%D0%B0%D0%BD"), "participant not encoded");
  ok(f.calls[0].url.includes("direction=all"), "direction");
  ok(f.calls[0].url.includes("since=c6"), "since");
  eq(api.nextCursor(r, []), "c7", "nextCursor priority");
});

await check("inbox fail-closed на 500", async () => {
  const f = makeFetch({ "/api/messages/inbox": { status: 500, body: {} } });
  let err = "";
  try { await api.fetchInbox({ fetchImpl: f, participant: "A" }); } catch (e) { err = e.message; }
  eq(err, "INBOX_STATUS_500", "reject");
});

await check("ack payload и header", async () => {
  const f = makeFetch({ "/api/messages/m1/ack": { status: 200, body: { ok: true } } });
  const r = await api.ackMessage({ fetchImpl: f, id: "m1", actor: "B", status: "replied", reply: "Принято" });
  eq(r.ok, true, "body");
  const c = f.calls[0];
  eq(c.url, "/api/messages/m1/ack", "exact ack URL");
  eq(c.opts.method, "POST", "ack method");
  eq(c.opts.headers["x-participant"], "B", "header");
  eq(JSON.parse(c.opts.body).status, "replied", "status");
  eq(JSON.parse(c.opts.body).reply, "Принято", "reply");
});

await check("ack fail-closed на 202", async () => {
  const f = makeFetch({ "/api/messages/m1/ack": { status: 202, body: {} } });
  let err = "";
  try { await api.ackMessage({ fetchImpl: f, id: "m1", actor: "B" }); } catch (e) { err = e.message; }
  eq(err, "ACK_STATUS_202", "reject");
});

await check("resolveParticipant приоритеты", () => {
  const doc = makeDocument();
  doc.documentElement.dataset.participant = "from-dom";
  eq(api.resolveParticipant(doc, { participant: "explicit" }), "explicit", "option");
  eq(api.resolveParticipant(doc, {}), "from-dom", "dataset");
  eq(api.resolveParticipant(makeDocument(), {}), "operator", "fallback");
});

await check("mount: ≤5 кнопок, все calm-hide-secondary", async () => {
  const doc = makeDocument();
  const msgs = Array.from({ length: 10 }, (_, i) => ({ id: `m${i}`, from: "A", subject: `S${i}` }));
  const f = makeFetch({ "/api/messages/inbox": { status: 200, body: { messages: msgs } } });
  const h = api.mount(doc, { fetchImpl: f, autoPoll: false, participant: "P" });
  for (let i = 0; i < 6; i++) await Promise.resolve();
  const buttons = doc.nodes.filter((n) => n.tagName === "BUTTON" && n.parentNode);
  eq(buttons.length, 5, "button count");
  ok(buttons.every((b) => b.className.includes("calm-hide-secondary")), "unmarked button");
  eq(doc.querySelector("[data-messaging-panel]"), h.element, "host registered");
  h.destroy();
  ok(!doc.body.children.includes(h.element), "destroy removes host");
});

await check("повторный poll использует since=cursor", async () => {
  const doc = makeDocument();
  const seen = [];
  let n = 0;
  const f = (url) => {
    seen.push(url);
    n++;
    return Promise.resolve({
      status: 200,
      json: () => Promise.resolve(n === 1 ? { cursor: "c7", messages: [{ id: "m1", from: "A", subject: "S" }] } : { cursor: "c8", messages: [] }),
    });
  };
  const h = api.mount(doc, { fetchImpl: f, participant: "P" });
  for (let i = 0; i < 6; i++) await Promise.resolve();
  eq(api.__timers.callbacks.length, 1, "polling timer registered");
  api.__timers.callbacks[0]();
  for (let i = 0; i < 6; i++) await Promise.resolve();
  eq(seen.length, 2, "two polls");
  ok(seen[0].includes("since="), "initial since present");
  ok(seen[1].includes("since=c7"), "second poll must use cursor c7, got " + seen[1]);
  h.destroy();
});

await check("mount идемпотентен", () => {
  const doc = makeDocument();
  const f = makeFetch({ "/api/messages/inbox": { status: 200, body: { messages: [] } } });
  const a = api.mount(doc, { fetchImpl: f, autoPoll: false });
  const before = doc.nodes.length;
  const b = api.mount(doc, { fetchImpl: f, autoPoll: false });
  eq(doc.nodes.length, before, "no second host created");
  ok(typeof b.destroy === "function", "idempotent mount returns destroy");
  a.destroy();
});

await check("авто-mount после DOMContentLoaded", async () => {
  const doc = makeDocument("loading");
  const f = makeFetch({ "/api/messages/inbox": { status: 200, body: { messages: [] } } });
  const sandbox = loadBrowser(doc, f);
  ok(sandbox.FrontierMessagingPanel, "global missing");
  eq(doc.querySelector("[data-messaging-panel]"), null, "mounted too early");
  doc._fire("DOMContentLoaded");
  for (let i = 0; i < 6; i++) await Promise.resolve();
  ok(doc.querySelector("[data-messaging-panel]"), "not mounted after DOMContentLoaded");
  doc._fire("DOMContentLoaded");
  eq(doc.nodes.filter((n) => n.attrs["data-messaging-panel"]).length, 1, "double mount");
});

await check("ADR-010: legacy messaging script не подключён к ядру /app", () => {
  // r2.1 core-only: панель «Написать / Входящие» вынесена из боевого /app.
  // Проверяем fail-closed: ядро и precache НЕ должны требовать legacy-скрипт.
  for (const rel of ["priv/ui/app.html", "priv/ui/sw.js"]) {
    const text = fs.readFileSync(uiAssetPath(repoRoot, rel), "utf8");
    ok(!text.includes("messaging_panel_v0_1_0.js"), `${rel}: legacy messaging script must NOT be wired`);
  }
  // Сам ассет остаётся доступным: контрактные проверки выше выполняются на нём.
  ok(fs.existsSync(jsPath), "legacy messaging panel asset missing");
});

if (failures.length) {
  console.error(`V0_1_0_MESSAGING_PANEL_SELFTEST_FAIL passed=${passed} failed=${failures.length}`);
  failures.forEach((f) => console.error("  - " + f));
  process.exit(1);
}
console.log(`V0_1_0_MESSAGING_PANEL_SELFTEST_PASS checks=${passed} failures=0`);
