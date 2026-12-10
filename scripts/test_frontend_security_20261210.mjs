#!/usr/bin/env node
/**
 * FrontierDoc frontend security regression suite (security sprint 2026-12-10).
 *
 * Closes WEB-01..WEB-06 from docs/security/2026-12-10-full-security-audit.md:
 *   WEB-01 audit bundle rendered as text, not raw innerHTML;
 *   WEB-02 command palette uses data-* + event delegation (no quote breakout);
 *   WEB-03 protocol parser output is text nodes;
 *   WEB-04 admin audit log / frontier verdict are text nodes;
 *   WEB-05 sync endpoint is HTTPS-only, same-origin/allowlist only, Bearer
 *         never leaves a trusted origin, offline-only stays the default;
 *   WEB-06 DAG/Merkle/redline/mobile document fields are escaped.
 *
 * Static checks + behaviour checks with a Node-only fake DOM and vm.
 * No external dependencies; no real tokens are ever read or printed.
 *
 * Usage: node scripts/test_frontend_security_20261210.mjs
 */
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";
import { createRequire } from "node:module";

const require = createRequire(import.meta.url);
const read = (p) => fs.readFileSync(p, "utf8");
const ui = read("priv/ui/index.html");
const syncSource = read("priv/ui/sync_settings_panel.js");
const shimSource = read("priv/ui/offline_shim.js");

const results = [];
function check(id, fn) {
  try {
    fn();
    results.push({ id, ok: true });
  } catch (err) {
    results.push({ id, ok: false, error: String(err && err.message || err) });
  }
}
async function checkAsync(id, fn) {
  try {
    await fn();
    results.push({ id, ok: true });
  } catch (err) {
    results.push({ id, ok: false, error: String(err && err.message || err) });
  }
}

// ---------------------------------------------------------------------------
// Minimal DOM (Node built-ins only). innerHTML is recorded but never evaluated.
// ---------------------------------------------------------------------------
function camelAttr(name) {
  return name.replace(/-([a-z])/g, (_m, ch) => ch.toUpperCase());
}
class FakeElement {
  constructor(tag) {
    this.tagName = String(tag).toUpperCase();
    this.children = [];
    this.parentNode = null;
    this.attrs = new Map();
    this.dataset = {};
    this.style = { cssText: "" };
    this.listeners = new Map();
    this.value = "";
    this.placeholder = "";
    this.type = "";
    this.checked = false;
    this._text = "";
    this._innerHTML = "";
  }
  set textContent(value) {
    this._text = String(value === null || value === undefined ? "" : value);
    this.children.forEach((child) => { child.parentNode = null; });
    this.children = [];
  }
  get textContent() {
    return this._text + this.children.map((c) => c.textContent).join("");
  }
  set innerHTML(value) { this._innerHTML = String(value); }
  get innerHTML() { return this._innerHTML; }
  setAttribute(key, value) {
    const v = String(value);
    this.attrs.set(key, v);
    if (key.startsWith("data-")) this.dataset[camelAttr(key.slice(5))] = v;
  }
  getAttribute(key) { return this.attrs.has(key) ? this.attrs.get(key) : null; }
  appendChild(child) {
    child.parentNode = this;
    this.children.push(child);
    return child;
  }
  addEventListener(type, fn) {
    if (!this.listeners.has(type)) this.listeners.set(type, []);
    this.listeners.get(type).push(fn);
  }
  dispatch(type, extra = {}) {
    const event = Object.assign({ preventDefault() {}, stopPropagation() {}, target: this }, extra);
    for (const fn of this.listeners.get(type) || []) fn(event);
  }
  closest(selector) {
    const attr = selector.startsWith("[data-") ? selector.slice(1, -1) : null;
    let node = this;
    while (node) {
      if (attr && node.getAttribute && node.getAttribute(attr) !== null) return node;
      node = node.parentNode;
    }
    return null;
  }
  descendants() {
    const out = [];
    const walk = (node) => node.children.forEach((child) => { out.push(child); walk(child); });
    walk(this);
    return out;
  }
}

function fakeDoc(elementsById = new Map()) {
  return {
    readyState: "complete",
    documentElement: new FakeElement("html"),
    createElement(tag) { return new FakeElement(tag); },
    createTextNode(text) {
      const el = new FakeElement("#text");
      el.textContent = text;
      return el;
    },
    getElementById(id) { return elementsById.get(id) || null; },
    querySelector(selector) { return selector === "#fd-aside-tech" || selector === "aside.aside" ? doc.__aside : null; },
    addEventListener() {},
    __aside: new FakeElement("aside")
  };
}

function makeStorage() {
  const m = new Map();
  return {
    getItem: (k) => (m.has(k) ? m.get(k) : null),
    setItem: (k, v) => m.set(k, String(v)),
    removeItem: (k) => m.delete(k)
  };
}

function extractFunction(code, name) {
  const lines = code.split("\n");
  const start = lines.findIndex((line) => new RegExp(`^    function\\s+${name}\\s*\\(`).test(line));
  assert.ok(start >= 0, `function ${name} not found`);
  for (let i = start + 1; i < lines.length; i += 1) {
    if (lines[i] === "    }") return lines.slice(start, i + 1).join("\n");
  }
  throw new Error(`unterminated function ${name}`);
}

// ---------------------------------------------------------------------------
// 1. Static gates WEB-01..WEB-06
// ---------------------------------------------------------------------------
check("WEB-01-static-audit-text", () => {
  assert.ok(!ui.includes("${JSON.stringify(bundle, null, 2)}</pre>"));
  assert.ok(ui.includes("auditPre.textContent = JSON.stringify(bundle, null, 2);"));
  assert.ok(/panel\.textContent = "";\s*panel\.appendChild\(auditBox\);/.test(ui));
});

check("WEB-02-static-palette-delegation", () => {
  assert.ok(!ui.includes('onclick="executeCommandPaletteItem(\'${it.code}\')"'));
  assert.ok(ui.includes('row.setAttribute("data-cmd-index", String(idx));'));
  assert.ok(ui.includes('event.target.closest("[data-cmd-index]")'));
  assert.ok(ui.includes('codeEl.textContent = String(it.code);'));
});

check("WEB-03-static-protocol-text", () => {
  assert.ok(!ui.includes("(Срок ${e.deadline_h} ч): ${e.text}"));
  assert.ok(ui.includes('line.textContent = "• " + e.id + " (Срок " + e.deadline_h + " ч): " + e.text;'));
});

check("WEB-04-static-admin-log-verdict", () => {
  assert.ok(!ui.includes('box.innerHTML = window.edmsAdminAuditLog.map('));
  assert.ok(ui.includes("row.textContent = String(line);"));
  assert.ok(!ui.includes('box.innerHTML = diagnostics.map('));
  assert.ok(ui.includes("codeEl.textContent = String(d.code);"));
  assert.ok(ui.includes('msgEl.textContent = ": " + String(d.message);'));
});

check("WEB-05-static-sync-https", () => {
  assert.ok(!syncSource.includes("/^https?:\\/\\/[^\\s]+$/i"));
  assert.ok(syncSource.includes("new URL(trimmed)"));
  assert.ok(syncSource.includes('protocol !== "https:"'));
  assert.ok(syncSource.includes("FRONTIER_SYNC_ALLOWED_ORIGINS"));
  assert.ok(syncSource.includes("isTrustedOrigin(parsed.origin, loc)"));
  assert.ok(shimSource.includes("function validateSyncEndpoint(raw)"));
  assert.ok(shimSource.includes("if (SYNC_TOKEN && SYNC_ALLOW_BEARER)"));
  assert.ok(!shimSource.includes('if (nextUrl && !/^https?:\\/\\//i.test(nextUrl))'));
  assert.ok(!/value="\$\{current\.url/.test(syncSource));
});

check("WEB-06-static-dom-fields", () => {
  assert.ok(!ui.includes('onclick="selectDagNode(\'${rootDoc ? rootDoc.doc_id'));
  assert.ok(ui.includes('data-dag-doc-id="${fdEscapeHtml('));
  assert.ok(ui.includes('event.target.closest("[data-dag-doc-id]")'));
  assert.ok(ui.includes('block.setAttribute("data-merkle-seq", String(b.seq));'));
  assert.ok(ui.includes("event.target.closest(\"[data-merkle-seq]\")"));
  const redline = extractFunction(ui, "renderRedlineDiffContent");
  assert.ok(redline.includes("fdEscapeHtml(d.doc_id)") && redline.includes("fdEscapeHtml(d.title)"));
  const mobile = extractFunction(ui, "renderMobileRmrCard");
  assert.ok(mobile.includes("fdEscapeHtml(d.reg_num)") && mobile.includes("fdEscapeHtml(d.title)"));
  const merkleInspector = ui.slice(ui.indexOf('merkle-block-inspector").innerHTML'), ui.indexOf("function selectRole"));
  assert.ok(!/\$\{selBlock\.(event|doc_id|actor|actor_kind|command_id|prev_hash|entry_hash)\}/.test(merkleInspector));
});

// ---------------------------------------------------------------------------
// 2. Behaviour: escaping helper and dynamic render functions from index.html
// ---------------------------------------------------------------------------
const PAYLOADS = [
  '<img src=x onerror=alert(1)>',
  "');alert(1);//",
  '"><script>alert(1)</script>',
  "&lt;&gt;'\""
];

check("WEB-01-behaviour-escape-helper", () => {
  const fnSource = extractFunction(ui, "fdEscapeHtml");
  const sandbox = { String };
  vm.runInNewContext(`${fnSource}\nthis.escape = fdEscapeHtml;`, sandbox);
  for (const payload of PAYLOADS.slice(0, 3)) {
    const out = sandbox.escape(payload);
    assert.ok(!out.includes("<") && !out.includes(">"), `raw angle brackets: ${out}`);
    assert.ok(!out.includes("'") && !out.includes('"'), `quote breakout: ${out}`);
    assert.ok(out !== payload && /&(?:lt|gt|quot|#39);/.test(out), `no entity emitted: ${out}`);
  }
});

check("WEB-04-behaviour-audit-log-text", () => {
  const doc = fakeDoc();
  const box = new FakeElement("div");
  const sandbox = {
    window: { edmsAdminAuditLog: PAYLOADS.map((p) => `[TOGGLE] ${p}`) },
    document: { getElementById: () => box, createElement: (t) => new FakeElement(t) }
  };
  vm.runInNewContext(extractFunction(ui, "renderAdminAuditLog"), sandbox);
  sandbox.renderAdminAuditLog();
  assert.equal(box.children.length, PAYLOADS.length);
  assert.equal(box.innerHTML, "");
  assert.ok(box.children.every((row) => row.tagName === "DIV" && row.textContent.startsWith("[TOGGLE]")));
  assert.ok(box.descendants().every((el) => !el.attrs.has("onclick")));
});

check("WEB-04-behaviour-verdict-quote-breakout", () => {
  const pill = new FakeElement("span");
  const box = new FakeElement("div");
  const elements = new Map([["admin-frontier-status-pill", pill], ["admin-frontier-diagnostics-box", box]]);
  const sandbox = {
    document: { getElementById: (id) => elements.get(id) || null, createElement: (t) => new FakeElement(t) }
  };
  vm.runInNewContext(extractFunction(ui, "showAdminFrontierVerdict"), sandbox);
  sandbox.showAdminFrontierVerdict("blocked", [{ code: "ADMIN-X');alert(1);//", message: PAYLOADS[0] }]);
  assert.equal(box.innerHTML, "");
  assert.equal(box.children.length, 1);
  assert.ok(box.textContent.includes("ADMIN-X');alert(1);//"));
  assert.ok(box.descendants().every((el) => !el.attrs.has("onclick") && el.tagName !== "SCRIPT"));
  sandbox.showAdminFrontierVerdict("allowed", []);
  assert.ok(box.textContent.includes("admin_feature_governance_frontier.gleam"));
  assert.equal(box.innerHTML, "");
});

check("WEB-02-behaviour-palette-click", () => {
  const box = new FakeElement("div");
  let executed = null;
  let closed = false;
  const sandbox = {
    window: {
      commandPaletteCatalog: [{ code: "MIRO');alert(1);//", kind: "SAP", title: "Полезная команда" }]
    },
    document: { getElementById: () => box, createElement: (t) => new FakeElement(t) },
    getUnifiedEasdDocs: () => [],
    switchWorkspace: () => {},
    selectRkDocument: () => {},
    closeCommandPalette: () => { closed = true; },
    executeCommandPaletteItem: (code) => { executed = code; }
  };
  vm.runInNewContext(extractFunction(ui, "filterCommandPalette"), sandbox);
  sandbox.filterCommandPalette("MIRO");
  assert.equal(box.innerHTML, "");
  assert.equal(box.children.length, 1);
  const row = box.children[0];
  assert.equal(row.getAttribute("data-cmd-index"), "0");
  assert.ok(row.textContent.includes("MIRO');alert(1);//"));
  assert.ok(row.descendants().every((el) => !el.attrs.has("onclick")));
  box.dispatch("click", { target: row });
  assert.equal(executed, "MIRO');alert(1);//");
  assert.equal(closed, true);
});

check("WEB-03-behaviour-protocol-payload", () => {
  const ta = new FakeElement("textarea");
  ta.value = "1. Срок: 4 ч " + PAYLOADS[0];
  const outBox = new FakeElement("div");
  const elements = new Map([["edms-protocol-source-textarea", ta], ["edms-protocol-extracted-box", outBox]]);
  const sandbox = {
    window: { matryoshkaTreeNodes: [] },
    document: { getElementById: (id) => elements.get(id) || null, createElement: (t) => new FakeElement(t) },
    renderResolutionMatryoshkaTree: () => {},
    showEdmsToast: () => {}
  };
  vm.runInNewContext(extractFunction(ui, "parseProtocolIntoResolutions"), sandbox);
  sandbox.parseProtocolIntoResolutions();
  assert.equal(outBox.innerHTML, "");
  assert.ok(outBox.textContent.includes(PAYLOADS[0]));
  assert.ok(outBox.descendants().every((el) => el.tagName !== "IMG" && el.tagName !== "SCRIPT" && !el.attrs.has("onclick")));
  assert.equal(sandbox.window.matryoshkaTreeNodes.length, 1);
});

check("WEB-06-behaviour-merkle-ribbon-text", () => {
  const ribbon = new FakeElement("div");
  const elements = new Map([["merkle-ribbon", ribbon]]);
  const sandbox = {
    auditLog: [{ seq: 1, stream_version: 1, event: PAYLOADS[0], doc_id: PAYLOADS[1], entry_hash: "abcdef0123456789" }],
    selectedMerkleSeq: 1,
    check: { ok: true, corruptedSeq: 0 },
    document: { getElementById: (id) => elements.get(id) || null, createElement: (t) => new FakeElement(t) },
    selectMerkleBlock: () => {}
  };
  const fnSource = extractFunction(ui, "renderDagAndMerkle");
  // renderDagAndMerkle is large; target the ribbon block by slicing its body.
  const ribbonStart = fnSource.indexOf('      const ribbon = document.getElementById("merkle-ribbon");');
  const ribbonEnd = fnSource.indexOf("      const selBlock = auditLog.find", ribbonStart);
  assert.ok(ribbonStart >= 0 && ribbonEnd > ribbonStart);
  const ribbonCode = fnSource.slice(ribbonStart, ribbonEnd);
  vm.runInNewContext(`(function(){${ribbonCode}})()`, sandbox);
  assert.equal(ribbon.innerHTML, "");
  assert.equal(ribbon.children.length, 1);
  const block = ribbon.children[0];
  assert.equal(block.getAttribute("data-merkle-seq"), "1");
  assert.ok(block.textContent.includes(PAYLOADS[0]) && block.textContent.includes(PAYLOADS[1]));
  assert.ok(block.descendants().every((el) => el.tagName !== "IMG" && !el.attrs.has("onclick")));
});

// ---------------------------------------------------------------------------
// 3. Behaviour: sync settings panel / offline shim security policy
// ---------------------------------------------------------------------------
const syncApi = require("../priv/ui/sync_settings_panel.js");
const APP_ORIGIN = "https://app.example.org";

check("WEB-05-behaviour-url-validation", () => {
  const loc = { origin: APP_ORIGIN };
  assert.equal(syncApi.validateSyncUrl("https://app.example.org/base///", { location: loc }).ok, true);
  assert.equal(syncApi.validateSyncUrl("https://app.example.org/base///", { location: loc }).value, "https://app.example.org/base");
  assert.equal(syncApi.validateSyncUrl("http://192.168.1.5:4000", { location: loc }).ok, false);
  assert.equal(syncApi.validateSyncUrl("http://localhost:4000", { location: loc }).ok, false);
  global.FRONTIER_SYNC_ALLOWED_ORIGINS = ["http://localhost:4000"];
  assert.equal(syncApi.validateSyncUrl("http://localhost:4000", { location: loc, allowInsecureLoopback: true }).ok, true);
  delete global.FRONTIER_SYNC_ALLOWED_ORIGINS;
  assert.equal(syncApi.validateSyncUrl("https://user:pass@app.example.org", { location: loc }).ok, false);
  assert.equal(syncApi.validateSyncUrl("javascript:alert(1)", { location: loc }).ok, false);
  assert.equal(syncApi.validateSyncUrl("https://evil.example.org", { location: loc }).ok, false);
  global.FRONTIER_SYNC_ALLOWED_ORIGINS = ["https://trusted.example.org:443"];
  assert.equal(syncApi.validateSyncUrl("https://trusted.example.org/sync", { location: loc }).ok, true);
  delete global.FRONTIER_SYNC_ALLOWED_ORIGINS;
});

check("WEB-05-behaviour-no-token-on-stale-config", () => {
  const storage = makeStorage();
  storage.setItem(syncApi.URL_KEY, "http://attacker.example.org/sync");
  storage.setItem(syncApi.TOKEN_KEY, "DO_NOT_PRINT");
  const state = syncApi.readSyncSettings(storage, { location: { origin: APP_ORIGIN } });
  assert.equal(state.mode, "offline_only");
  assert.equal(state.url, "");
  assert.equal(state.hasToken, false);
  assert.equal(state.allowBearer, false);
});

checkAsync("WEB-05-behaviour-panel-dom-breakout", async () => {
  const storage = makeStorage();
  const maliciousUrl = "https://app.example.org/\"><img src=x onerror=alert(1)>";
  storage.setItem(syncApi.URL_KEY, maliciousUrl);
  storage.setItem(syncApi.TOKEN_KEY, "DO_NOT_PRINT");
  const doc = fakeDoc();
  const listeners = [];
  global.window = {
    localStorage: storage,
    location: { origin: APP_ORIGIN },
    addEventListener: () => {}
  };
  global.document = doc;
  global.location = global.window.location;
  global.MutationObserver = class { observe() {} };
  syncApi.mountPanel();
  const panel = doc.__aside.children[0];
  assert.ok(panel, "panel not mounted");
  assert.equal(panel.children.some((el) => el.tagName === "IMG"), false);
  const urlInput = panel.descendants().find((el) => el.getAttribute("data-sync-url") !== null);
  assert.ok(urlInput, "url input not found");
  assert.equal(urlInput.value, maliciousUrl);
  const all = [panel, ...panel.descendants()];
  assert.ok(all.every((el) => el.innerHTML === ""), "raw HTML sink used in sync panel");
  assert.ok(all.every((el) => !el.attrs.has("onclick")));
  assert.ok(!all.some((el) => el.tagName === "SCRIPT"));
  delete global.window;
  delete global.document;
  delete global.MutationObserver;
  delete global.location;
});

check("WEB-05-behaviour-shim-policy", () => {
  assert.ok(shimSource.includes("trustedSyncOrigin(parsed.origin)"));
  assert.ok(shimSource.includes('var SYNC_TOKEN = SYNC_URL ? localSetting("frontierdoc_sync_token") : "";'));
  assert.ok(shimSource.includes("var checked = validateSyncEndpoint(nextUrl);"));
  // Ensure no raw-token logging path was introduced.
  assert.ok(!/console\.log\([^)]*SYNC_TOKEN/.test(shimSource));
  assert.ok(!/console\.log\([^)]*TOKEN_KEY/.test(syncSource));
});

// ---------------------------------------------------------------------------
console.log("");
for (const item of results) {
  console.log(`${item.ok ? "PASS" : "FAIL"} ${item.id}${item.error ? ` :: ${item.error}` : ""}`);
}
const failed = results.filter((x) => !x.ok).length;
console.log(`FRONTEND_SECURITY_20261210_${failed === 0 ? "PASS" : "FAIL"} total=${results.length} failed=${failed}`);
process.exitCode = failed === 0 ? 0 : 1;
