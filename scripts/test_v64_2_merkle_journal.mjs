// FrontierDoc v64.2.0 — автотест панели «Журнал Меркла (WAL)».
// Проверяет: чтение существующей ручки /api/audit/export, отображение только
// безопасных полей (номер блока, событие, id документа, префикс хеша),
// отсутствие ПДн и деталей события, экранирование HTML и честный офлайн-режим.
// Запуск: node scripts/test_v64_2_merkle_journal.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");
const code = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/merkle_journal_panel.js"), "utf8");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
  console.log(`PASS ${name}`);
}

const sandbox = { window: {}, document: {}, console };
vm.createContext(sandbox);
vm.runInContext(code, sandbox);
const journal = sandbox.window.FrontierMerkleJournal;

test("M-01 Панель публикует публичный API", () => {
  assert.ok(journal && typeof journal.open === "function", "Нет window.FrontierMerkleJournal.open");
  assert.equal(journal.version, "64.2.0");
});

test("M-02 Используется существующая ручка /api/audit/export", () => {
  assert.ok(code.includes('"/api/audit/export"'), "Панель не обращается к /api/audit/export");
});

const bundle = {
  exported_at: "2026-11-28T06:00:00Z",
  merkle_integrity: { status: "ok", blocks: 3510, legacy_unverifiable_count: 2 },
  documents_count: 12,
  audit_chain: [
    { seq: 3509, event: "DOC_BROADCASTED", doc_id: "FD-2026-001", actor: "caesar",
      details: { full_name: "Иванов И. И.", passport: "1234 567890", salary: 90000 },
      prev_hash: "aa".repeat(32), entry_hash: "bb".repeat(32) },
    { seq: 3510, event: "DECISION_SIGNED", doc_id: "FD-2026-002", actor: "gallia",
      details: { full_name: "Петров П. П." }, prev_hash: "bb".repeat(32), entry_hash: "cc".repeat(32) },
  ],
};

const html = journal.renderBody(bundle);

test("M-03 Показаны номер блока, событие, документ и префикс хеша", () => {
  for (const must of ["3510", "DECISION_SIGNED", "FD-2026-002", "cccccccccccc…"]) {
    assert.ok(html.includes(must), `Нет обязательного значения ${must}`);
  }
});

test("M-04 Новые блоки сверху (обратный порядок)", () => {
  assert.ok(html.indexOf("3510") < html.indexOf("3509"), "Порядок блоков не обратный");
});

test("M-05 Нет ПДн и деталей события", () => {
  for (const banned of ["Иванов", "Петров", "passport", "567890", "salary", "90000", "details", "caesar", "gallia"]) {
    assert.ok(!html.includes(banned), `Утечка в разметку: ${banned}`);
  }
});

test("M-06 Статус и счётчики видны спокойной меткой", () => {
  assert.ok(html.includes("mj-pill mj-ok"), "Нет пастельной метки OK");
  assert.ok(html.includes("цепь цела"), "Нет человекочитаемой подписи статуса");
  assert.ok(html.includes("3510"), "Нет числа блоков");
});

test("M-07 HTML-инъекция в поле экранируется", () => {
  const evil = journal.renderBody({
    merkle_integrity: { status: "ok", blocks: 1, legacy_unverifiable_count: 0 },
    audit_chain: [{ seq: 1, event: '<img src=x onerror="alert(1)">', doc_id: "</td><script>x</script>", entry_hash: "dd".repeat(32) }],
  });
  assert.ok(!evil.includes("<img"), "Инъекция <img> попала в разметку");
  assert.ok(!evil.includes("<script>"), "Инъекция <script> попала в разметку");
  assert.ok(evil.includes("&lt;img"), "Нет экранирования &lt;img");
});

test("M-08 Офлайн-режим честный (без демо-данных)", () => {
  const offline = journal.renderOffline("Сервер :4000 не ответил (HTTP 503).");
  assert.ok(offline.includes("автономном режиме"), "Нет пометки автономного режима");
  assert.ok(offline.includes("HTTP 503"), "Нет причины отказа");
  assert.ok(!offline.includes("mj-table"), "В офлайне рисуется таблица с выдуманными блоками");
});

test("M-09 Есть отдельная кнопка сворачивания с aria-expanded (Д1)", () => {
  assert.ok(code.includes("data-mj-close"), "Нет кнопки «Скрыть»");
  assert.ok(code.includes('setAttribute("aria-expanded"'), "Нет aria-expanded");
  assert.ok(code.includes("removeAttribute(\"hidden\")"), "Повторный вход не раскрывает панель идемпотентно");
});

test("M-10 Классы соответствуют DESIGN.md (пастель только для статуса)", () => {
  const css = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/app.css"), "utf8");
  for (const cls of [".mj-panel", ".mj-table", ".mj-ok", ".mj-warn", ".mj-danger"]) {
    assert.ok(css.includes(cls), `Нет стиля ${cls}`);
  }
  assert.ok(!/\.mj-panel\{[^}]*box-shadow/.test(css), "У панели тень (запрещено)");
});

console.log(`MERKLE_JOURNAL_OK ${passed}/${passed}`);
