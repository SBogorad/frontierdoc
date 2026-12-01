#!/usr/bin/env node
/* v66.0.0 — присутствие и гигиена панели «Допуск ассистента» (аналог V65-13).
 * Проверяет: файл существует, экспортирует API, 0 raw-HTML-вставок и 0 alert,
 * 4 уровня допуска 0..3, подключение в app.html и PRECACHE sw.js,
 * а также наличие файла в распакованном APK (если передан --apk-assets). */
import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.cwd();
const SRC = path.join(ROOT, "priv/ui/assistant_gate_v66_panel.js");
const APP = path.join(ROOT, "priv/ui/app.html");
const SW = path.join(ROOT, "priv/ui/sw.js");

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

const app = fs.readFileSync(APP, "utf8");
assert.ok(app.includes("/app/static/assistant_gate_v66_panel.js"), "панель не подключена в app.html");
const sw = fs.readFileSync(SW, "utf8");
assert.ok(sw.includes('"/app/static/assistant_gate_v66_panel.js"'), "панель отсутствует в PRECACHE sw.js");

for (const marker of ["Human Gate", "Решено ассистентом", "override_rate", "unstructured_clause_detected", "ISO 9001"]) {
  assert.ok(src.includes(marker), `в панели нет обязательного блока: ${marker}`);
}

const apkIdx = process.argv.indexOf("--apk-assets");
if (apkIdx !== -1 && process.argv[apkIdx + 1]) {
  const apkAsset = path.join(process.argv[apkIdx + 1], "app/static/assistant_gate_v66_panel.js");
  assert.ok(fs.existsSync(apkAsset), "панели нет в собранном APK");
  assert.ok(fs.readFileSync(apkAsset, "utf8").includes("FrontierAssistantGateV66"), "APK-копия повреждена");
}

console.log("V66_ASSISTANT_GATE_PANEL_OK (присутствие, гигиена, 4 уровня, подключение)"); 
