#!/usr/bin/env node
/* v66.0.0 — гигиена изолированной legacy-панели и fail-closed контур ADR-010/r2.1.
 * Проверяет: файл существует, экспортирует API, 0 raw-HTML-вставок и 0 alert,
 * 4 уровня допуска 0..3; legacy-скрипт и мост НЕ подключены к core /app и sw.js,
 * а Human Gate доступен через app_core.js/S-01. APK-контур обязан содержать только core. */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.cwd();
const SRC = uiAssetPath(ROOT, "priv/ui/assistant_gate_v66_panel.js");
const APP = uiAssetPath(ROOT, "priv/ui/app.html");
const SW = uiAssetPath(ROOT, "priv/ui/sw.js");

const src = fs.readFileSync(SRC, "utf8");
const sandbox = { window: {}, document: { createElement: () => ({ appendChild() {}, setAttribute() {}, addEventListener() {}, style: {}, classList: { add() {} } }), getElementById: () => null, head: { appendChild() {} } }, console };
sandbox.window = sandbox;
sandbox.window.addEventListener = () => {};
sandbox.document.head = { appendChild() {} };
vm.createContext(sandbox);
vm.runInContext(src, sandbox, { filename: "assistant_gate_v66_panel.js" });

const api = sandbox.FrontierAssistantGateV66;
assert.ok(api, "панель должна экспортировать window.FrontierAssistantGateV66");
assert.equal(api.version, "66.0.0");
assert.deepEqual(Object.keys(api.levels).sort(), ["0", "1", "2", "3"], "должны быть 4 уровня допуска 0..3");
assert.equal(typeof api.render, "function");

assert.ok(!src.includes("innerHTML"), "запрещены raw-HTML-вставки");
assert.ok(!/\balert\s*\(/.test(src), "запрещён alert()");
assert.ok(!/\beval\s*\(/.test(src), "запрещён eval()");
assert.ok(!/https?:\/\//i.test(src), "STATIC_ONLY: запрещены внешние URL");

const app = fs.readFileSync(APP, `utf8`);
assert.ok(!app.includes(`/app/static/assistant_gate_v66_panel.js`), `ADR-010/r2.1: legacy assistant gate panel must not be wired into app.html`);
assert.ok(!app.includes(`/app/static/docgraph_bridge.js`), `ADR-010/r2.1: legacy docgraph_bridge.js must not be wired into app.html`);
// Д6 r2.1: вместо legacy-панели core /app монтирует Human Gate на реальных полях S-01.
assert.ok(/id="fd-human-gate"/.test(app) && app.includes(`data-human-gate="1"`), `в app.html нет контейнера #fd-human-gate (ADR-010 core Human Gate)`);
for (const field of [`signed_by_human_mchd_003`, `agent_processing_allowed`]) {
  assert.ok(app.includes(`data-hg-field="${field}"`), `в Human Gate нет поля ${field}`);
}
assert.ok(app.includes(`/app/static/s16_process_graph_panel.js`), `в app.html не подключён core S-16 process graph panel`);
assert.ok(app.includes(`/app/static/app_core.js`), `в app.html не подключён app_core.js`);
const sw = fs.readFileSync(SW, `utf8`);
assert.ok(!sw.includes(`"/app/static/assistant_gate_v66_panel.js"`), `ADR-010/r2.1: legacy assistant gate panel must not be in sw.js PRECACHE`);
assert.ok(!sw.includes(`"/app/static/docgraph_bridge.js"`), `ADR-010/r2.1: legacy docgraph_bridge.js must not be in sw.js PRECACHE`);
const precache = sw.match(/const\s+PRECACHE_URLS\s*=\s*\[([\s\S]*?)\];/);
assert.ok(precache, `sw.js PRECACHE_URLS not found`);
const precacheUrls = Array.from(precache[1].matchAll(/"([^"]+)"/g), (m) => m[1]).sort();
assert.deepEqual(precacheUrls, [`/app/static/tokens.css`, `/app/static/app_core.js`, `/app/static/cms_auth_panel.js`, `/app/static/cms_groups_admin_panel.js`, `/app/static/s01_document_editor_panel.js`, `/app/static/personal_ai_assistant_widget.js`, `/app/static/s01_document_card_preview.js`, `/app/static/s16_process_graph_panel.js`, `/app/static/lustre_boot.js`].sort(), `sw.js PRECACHE must contain only ADR-012 core URLs plus the Lustre boot loader`);
assert.ok(!precacheUrls.includes(`/app`), `ADR-012: root /app must be network-only`);
assert.ok(!precacheUrls.some((u) => u.includes(`/lustre/`)), `ADR-012: Lustre bundle must be network-first`);

for (const marker of ["Human Gate", "Решено ассистентом", "override_rate", "unstructured_clause_detected", "ISO 9001"]) {
  assert.ok(src.includes(marker), `в панели нет обязательного блока: ${marker}`);
}

const apkIdx = process.argv.indexOf(`--apk-assets`);
if (apkIdx !== -1 && process.argv[apkIdx + 1]) {
  const publicDir = process.argv[apkIdx + 1];
  assert.ok(!fs.existsSync(path.join(publicDir, `app/static/assistant_gate_v66_panel.js`)), `ADR-010: legacy panel must not be packaged into APK`);
  assert.ok(!fs.existsSync(path.join(publicDir, `app/static/docgraph_bridge.js`)), `ADR-010: legacy docgraph_bridge.js must not be packaged into APK`);
  const apkCore = path.join(publicDir, `app/static/app_core.js`);
  assert.ok(fs.existsSync(apkCore), `в APK нет app_core.js`);
  assert.ok(fs.readFileSync(apkCore, `utf8`).includes(`FrontierAppCore`), `APK-копия app_core.js повреждена`);
  const apkIndex = path.join(publicDir, `index.html`);
  if (fs.existsSync(apkIndex)) {
    const idx = fs.readFileSync(apkIndex, `utf8`);
    assert.ok(!idx.includes(`assistant_gate_v66_panel.js`), `APK index.html не должен подключать legacy-панель`);
    assert.ok(!idx.includes(`docgraph_bridge.js`), `APK index.html не должен подключать legacy docgraph_bridge.js`);
    assert.ok(/id="fd-human-gate"/.test(idx) && idx.includes(`data-human-gate="1"`), `в APK index.html нет core Human Gate`);
    assert.ok(idx.includes(`app_core.js`), `в APK index.html не подключён app_core.js`);
  }
}

console.log(`V66_ASSISTANT_GATE_PANEL_OK (гигиена изолированной legacy-панели, 4 уровня; ADR-010 fail-closed: legacy не в app.html/sw.js/APK, core Human Gate + S-16 на месте)`);
