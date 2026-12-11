// Парные негативные и сквозные тесты к пакету «Архимеда» v65.0 (№409 / Директива №410).
// Проверяют таксономию 4 групп Слоя II, потоки «Инициатива / Исполнение»,
// инварианты графа доверенностей (No Privilege Escalation, SIGNATORY_NOT_HUMAN, Fail-Closed
// при agent_processing_allowed=false и отзыве доверенности), «честную сверку» импорта
// и сквозной сценарий «одного живого рабочего дня».
// Запуск: node scripts/test_v65_0_layer2_and_mandate_invariants.mjs

import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

const schema = JSON.parse(fs.readFileSync(path.join(rootDir, "config/layer2_document_schema_v65.json"), "utf8"));
const exCode = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/layer2_document_and_mandates.ex"), "utf8");
const jsCode = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/layer2_v65_workspace_panel.js"), "utf8");
const appHtml = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/app.html"), "utf8");
const swJs = fs.readFileSync(uiAssetPath(rootDir, "priv/ui/sw.js"), "utf8");

const sandbox = { window: {}, console };
sandbox.window = sandbox;
vm.runInNewContext(jsCode, sandbox, { filename: "layer2_v65_workspace_panel.js" });

const L2 = sandbox.FrontierLayer2V65;
assert.ok(L2 && typeof L2.validateDocument === "function", "FrontierLayer2V65 не загружен");

let passed = 0;
function test(id, title, fn) {
  fn();
  passed += 1;
  console.log(`PASS ${id} ${title}`);
}

test("V65-01", "Таксономия Слоя II содержит ровно 4 группы и исключает финансовый класс (№409 п. 2.1)", () => {
  const groups = Object.keys(schema.document_groups);
  assert.deepStrictEqual(groups.sort(), ["INFORMATIONAL", "ORGANIZATIONAL", "PERSONNEL", "TECHNICAL"]);
  assert.strictEqual(schema.financial_class_excluded, true);
  const fin = L2.validateDocument({ group: "FINANCIAL", kind: "invoice", agent_processing_allowed: false });
  assert.strictEqual(fin.ok, false);
  assert.strictEqual(fin.code, "FINANCIAL_CLASS_EXCLUDED");
});

test("V65-02", "Автоматический расчёт mutable и блокировка registrable после этапа подготовки", () => {
  const draft = L2.validateDocument({ group: "INFORMATIONAL", kind: "letter", lifecycle_status: "draft", agent_processing_allowed: true });
  assert.strictEqual(draft.ok, true);
  assert.strictEqual(draft.document.mutable, true);
  assert.strictEqual(L2.setRegistrable(draft.document, true).ok, true);

  const signed = L2.validateDocument({ group: "ORGANIZATIONAL", kind: "decree", lifecycle_status: "signed", agent_processing_allowed: false });
  assert.strictEqual(signed.ok, true);
  assert.strictEqual(signed.document.mutable, false);
  const lockRes = L2.setRegistrable(signed.document, false);
  assert.strictEqual(lockRes.ok, false);
  assert.strictEqual(lockRes.code, "REGISTRABLE_LOCKED_AFTER_DRAFT");

  // v65.2.0 (ГОСТ Р 7.0.97 — 2025 / ISO 9001): «Поручение» — организационно-распорядительный
  // :record, а не INFORMATIONAL; greeting/notice — :informal.
  assert.strictEqual(
    L2.validateDocument({ group: "INFORMATIONAL", kind: "order", agent_processing_allowed: true }).code,
    "INVALID_DOCUMENT_KIND",
    "order больше не относится к INFORMATIONAL"
  );
  assert.strictEqual(L2.validateDocument({ group: "ORGANIZATIONAL", kind: "order", agent_processing_allowed: true }).ok, true);
  assert.strictEqual(L2.validateDocument({ group: "INFORMATIONAL", kind: "greeting", agent_processing_allowed: true }).ok, true);
  assert.strictEqual(L2.validateDocument({ group: "INFORMATIONAL", kind: "notice", agent_processing_allowed: true }).ok, true);
});

test("V65-03", "Строгое разделение потоков «Инициатива / Исполнение» (№409 п. 3.1)", () => {
  assert.strictEqual(L2.routeWorkspaceStream("created").stream, "initiative");
  assert.strictEqual(L2.routeWorkspaceStream("signing").stream, "initiative");
  assert.strictEqual(L2.routeWorkspaceStream("approval").stream, "execution");
  assert.strictEqual(L2.routeWorkspaceStream("review").stream, "execution");
  assert.strictEqual(L2.routeWorkspaceStream("execute_order").stream, "execution");
});

test("V65-04", "[Инвариант 1 — No Privilege Escalation] Передоверие прав выше собственных отклоняется", () => {
  const sluzhbaMandate = { permissions: ["read", "comment", "execute"], visible_doc_ids: ["doc-upr-1"], revoked: false };
  const esc = L2.delegateAccess(sluzhbaMandate, { id: "otdel-1", kind: "human", unit: "Отдел" }, ["read", "sign"], "INHERIT_CHAIN");
  assert.strictEqual(esc.ok, false);
  assert.strictEqual(esc.code, "NO_PRIVILEGE_ESCALATION");
});

test("V65-05", "[Инвариант 1 — SIGNATORY_NOT_HUMAN] Передача права подписи агенту запрещена даже от руководителя с правом sign", () => {
  const bossMandate = { permissions: ["read", "approve", "sign", "delegate"], visible_doc_ids: ["doc-upr-1"], revoked: false };
  const agentSign = L2.delegateAccess(bossMandate, { id: "agent-01", kind: "agent", unit: "Отдел" }, ["read", "sign"], "INHERIT_CHAIN");
  assert.strictEqual(agentSign.ok, false);
  assert.strictEqual(agentSign.code, "SIGNATORY_NOT_HUMAN");
});

test("V65-06", "[Инвариант 2 — Fail-Closed] Флаг «Обработка агентами: Не допускается» блокирует агента даже при действующей доверенности", () => {
  const doc = { uuid: "doc-upr-1", agent_processing_allowed: false };
  const bossMandate = { permissions: ["read", "execute"], visible_doc_ids: ["doc-upr-1"], revoked: false };
  const del = L2.delegateAccess(bossMandate, { id: "agent-01", kind: "agent", current_doc_id: "doc-upr-1" }, ["read"], "INHERIT_CHAIN");
  assert.strictEqual(del.ok, true);
  assert.strictEqual(del.mandate.signatory_flag, "SIGNATORY_NOT_HUMAN");

  const acc = L2.evaluateAccess(doc, del.mandate, "read");
  assert.strictEqual(acc.ok, false);
  assert.strictEqual(acc.code, "AGENT_PROCESSING_FORBIDDEN");
});

test("V65-07", "[Инвариант 2 — Fail-Closed] Отзыв доверенности мгновенно прекращает доступ и запрещает дальнейшее передоверие", () => {
  const doc = { uuid: "doc-upr-1", agent_processing_allowed: true };
  const parent = { permissions: ["read", "execute"], visible_doc_ids: ["doc-upr-1"], revoked: false };
  const del = L2.delegateAccess(parent, { id: "otdel-1", kind: "human", current_doc_id: "doc-upr-1" }, ["read"], "INHERIT_CHAIN");
  const revoked = L2.revokeMandate(del.mandate);
  assert.strictEqual(L2.evaluateAccess(doc, revoked, "read").code, "MANDATE_REVOKED");
  assert.strictEqual(L2.delegateAccess(revoked, { id: "otdel-2", kind: "human" }, ["read"], "INHERIT_CHAIN").code, "MANDATE_REVOKED");
});

test("V65-08", "Граф доверенностей: Режим А (INHERIT_CHAIN) открывает цепочку [Управление -> Служба -> Отдел], Режим Б (ISOLATE_CURRENT) скрывает исходный документ", () => {
  const docUpr = { uuid: "doc-upr-1", agent_processing_allowed: true };
  const docSlu = { uuid: "doc-slu-2", agent_processing_allowed: true };
  const sluzhba = { permissions: ["read", "execute"], visible_doc_ids: ["doc-upr-1", "doc-slu-2"], revoked: false };

  const modeA = L2.delegateAccess(sluzhba, { id: "otdel-a", kind: "human", current_doc_id: "doc-slu-2" }, ["read"], "INHERIT_CHAIN");
  assert.strictEqual(L2.evaluateAccess(docUpr, modeA.mandate, "read").ok, true);
  assert.strictEqual(L2.evaluateAccess(docSlu, modeA.mandate, "read").ok, true);

  const modeB = L2.delegateAccess(sluzhba, { id: "otdel-b", kind: "human", current_doc_id: "doc-slu-2" }, ["read"], "ISOLATE_CURRENT");
  assert.strictEqual(L2.evaluateAccess(docSlu, modeB.mandate, "read").ok, true);
  const uprCheck = L2.evaluateAccess(docUpr, modeB.mandate, "read");
  assert.strictEqual(uprCheck.ok, false);
  assert.strictEqual(uprCheck.code, "CHAIN_ISOLATED");
});

test("V65-09", "Алгоритм «честной сверки» импорта: 0 скрытых автоисправлений и все 3 выбора пользователя", () => {
  const orig = [{ text: "Пункт 1: срок 10 дней" }];
  const imp = [{ text: "Пункт 1: срок 30 дней" }];
  const ask = L2.reconcileImport(orig, imp);
  assert.strictEqual(ask.status, "NEEDS_USER_CHOICE");
  assert.strictEqual(ask.silent_autofix, false);
  assert.strictEqual(ask.diffs.length, 1);

  assert.strictEqual(L2.reconcileImport(orig, imp, "REJECT_IMPORT").working_blocks[0].text, orig[0].text);
  assert.strictEqual(L2.reconcileImport(orig, imp, "REPLACE_WORKING_COPY").working_blocks[0].text, imp[0].text);
  const marked = L2.reconcileImport(orig, imp, "MARK_DIVERGENCE");
  assert.strictEqual(marked.divergence_flag, true);
});

test("V65-10", "Сквозной сценарий «одного живого рабочего дня» (создание -> согласование -> подписание человеком -> офлайн)", () => {
  // 1. Создание в Инициативе
  const created = L2.validateDocument({ uuid: "doc-day-1", group: "ORGANIZATIONAL", kind: "directive", lifecycle_status: "draft", agent_processing_allowed: false });
  assert.strictEqual(created.ok, true);
  assert.strictEqual(L2.routeWorkspaceStream("created").stream, "initiative");
  // 2. Согласование в Исполнении
  assert.strictEqual(L2.routeWorkspaceStream("approval").stream, "execution");
  // 3. Подписание в Инициативе только человеком (агент блокируется)
  const humanMandate = { actor_kind: "human", permissions: ["read", "sign"], current_doc_id: "doc-day-1", visible_doc_ids: ["doc-day-1"], revoked: false };
  const agentMandate = { actor_kind: "agent", permissions: ["read"], current_doc_id: "doc-day-1", visible_doc_ids: ["doc-day-1"], revoked: false };
  assert.strictEqual(L2.evaluateAccess(created.document, humanMandate, "sign").ok, true);
  assert.strictEqual(L2.evaluateAccess(created.document, agentMandate, "sign").code, "AGENT_PROCESSING_FORBIDDEN");
  // 4. Финальный статус signed -> неизменяемый
  const finalDoc = L2.validateDocument({ ...created.document, lifecycle_status: "signed" });
  assert.strictEqual(finalDoc.document.mutable, false);
});

test("V65-11", "Согласованность Elixir-модуля Layer2DocumentAndMandates с контрактом и инвариантами", () => {
  assert.ok(exCode.includes("defmodule FrontierDoc.Layer2DocumentAndMandates"));
  for (const fn of ["def validate_document(", "def set_registrable(", "def route_workspace_stream(", "def delegate_access(", "def evaluate_access(", "def reconcile_import("]) {
    assert.ok(exCode.includes(fn), `Отсутствует функция ${fn} в layer2_document_and_mandates.ex`);
  }
  for (const code of ["FINANCIAL_CLASS_EXCLUDED", "NO_PRIVILEGE_ESCALATION", "SIGNATORY_NOT_HUMAN", "AGENT_PROCESSING_FORBIDDEN", "MANDATE_REVOKED", "CHAIN_ISOLATED"]) {
    assert.ok(exCode.includes(code), `Отсутствует код отказа ${code}`);
  }
});

test(`V65-12`, `ADR-010 fail-closed: legacy Слой II не подключён к core /app`, () => {
  assert.ok(!jsCode.includes(`innerHTML`), `В layer2_v65_workspace_panel.js запрещён сырой innerHTML`);
  assert.ok(!jsCode.includes(`alert(`), `В layer2_v65_workspace_panel.js запрещён alert()`);
  assert.ok(!/\.fab|fab-btn|position\s*:\s*fixed|linear-gradient|box-shadow|Roboto|https?:\/\//i.test(jsCode), `Нарушение DESIGN.md / STATIC_ONLY`);
  assert.ok(!appHtml.includes(`/app/static/layer2_v65_workspace_panel.js`), `ADR-010: legacy layer2 script must not be wired into app.html`);
  assert.ok(!swJs.includes(`"/app/static/layer2_v65_workspace_panel.js"`), `ADR-010: legacy layer2 script must not be in sw.js PRECACHE`);
  const scriptSrcs = Array.from(appHtml.matchAll(/<script\b[^>]*\bsrc="([^"]+)"/g), (m) => m[1]).sort();
  assert.deepStrictEqual(scriptSrcs, [`/app/static/app_core.js`, `/app/static/cms_auth_panel.js`, `/app/static/cms_groups_admin_panel.js`, `/app/static/personal_ai_assistant_widget.js`, `/app/static/s01_document_card_preview.js`, `/app/static/s01_document_editor_panel.js`, `/app/static/s16_process_graph_panel.js`, `/app/static/lustre_boot.js`].sort(), `app.html must wire only the seven ADR-012 core scripts plus the external Lustre boot loader`);
  assert.ok(appHtml.includes(`data-lustre-bundle="/app/static/lustre/frontierdoc_ui.js"`), `ADR-012: /app must declare the Lustre bundle via data-lustre-bundle`);
  assert.ok(!appHtml.includes(`<script src="/app/static/lustre/frontierdoc_ui.js"`), `ADR-012: Lustre bundle must be loaded network-first, not as a static script`);
  assert.ok(appHtml.includes(`id="fd-human-gate"`) && appHtml.includes(`data-human-gate="1"`), `ADR-010: /app must render the core Human Gate`);
  assert.ok(appHtml.includes(`data-hg-field="agent_processing_allowed"`), `ADR-010: core Human Gate must bind agent_processing_allowed`);
  const precache = swJs.match(/const\s+PRECACHE_URLS\s*=\s*\[([\s\S]*?)\];/);
  assert.ok(precache, `sw.js PRECACHE_URLS not found`);
  const precacheUrls = Array.from(precache[1].matchAll(/"([^"]+)"/g), (m) => m[1]).sort();
  assert.deepStrictEqual(precacheUrls, [`/app/static/tokens.css`, `/app/static/app_core.js`, `/app/static/cms_auth_panel.js`, `/app/static/cms_groups_admin_panel.js`, `/app/static/s01_document_editor_panel.js`, `/app/static/personal_ai_assistant_widget.js`, `/app/static/s01_document_card_preview.js`, `/app/static/s16_process_graph_panel.js`, `/app/static/lustre_boot.js`].sort(), `sw.js PRECACHE must contain only ADR-012 core URLs plus the Lustre boot loader`);
  assert.ok(!precacheUrls.includes(`/app`), `ADR-012: root /app must be network-only, never precached`);
  assert.ok(!precacheUrls.some((u) => u.includes(`/lustre/`)), `ADR-012: Lustre bundle must be network-first, never precached`);
  assert.ok(!/турникет|нитка графика/i.test(jsCode + exCode), `Нарушение Clean-Room`);
});

test("V65-13", "Д5 (регрессия): онтология ГОСТ Р 7.0.97 дошла до UI — entity_class у всех видов, «Поручение» в ORGANIZATIONAL/record", () => {
  const taxonomy = L2.taxonomy;
  assert.ok(taxonomy, "taxonomy не экспортирована");
  const kinds = [];
  for (const group of Object.keys(taxonomy)) {
    for (const k of taxonomy[group].kinds) {
      kinds.push(k);
      assert.ok(["rule", "record", "informal"].includes(k.entity_class), `Вид ${k.id} без валидного entity_class`);
    }
  }
  assert.ok(kinds.length >= 21, `Ожидалось >= 21 вида, получено ${kinds.length}`);

  const orderKind = taxonomy.ORGANIZATIONAL.kinds.find((k) => k.id === "order");
  assert.ok(orderKind, "Поручение (order) отсутствует в ORGANIZATIONAL");
  assert.strictEqual(orderKind.entity_class, "record");
  assert.ok(!taxonomy.INFORMATIONAL.kinds.some((k) => k.id === "order"), "Поручение не должно быть в INFORMATIONAL");
  assert.ok(taxonomy.INFORMATIONAL.kinds.some((k) => k.id === "greeting"), "Нет Поздравления (greeting) в INFORMATIONAL");
  assert.ok(taxonomy.INFORMATIONAL.kinds.some((k) => k.id === "notice"), "Нет Уведомления (notice) в INFORMATIONAL");

  // Паритет UI-классов с канонической схемой config/layer2_document_schema_v65.json
  const canonical = schema.kind_to_entity_class;
  for (const k of kinds) {
    if (Object.prototype.hasOwnProperty.call(canonical, k.id)) {
      assert.strictEqual(k.entity_class, canonical[k.id], `Рассинхронизация класса вида ${k.id}`);
    }
  }
});

console.log(`V65_0_LAYER2_AND_MANDATES_TEST_OK ${passed}/${passed}`);
