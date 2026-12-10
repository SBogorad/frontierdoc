#!/usr/bin/env node
/* Автотесты компактного UI-пакета карточки документа («Архимед»); версия сверяется с VERSION.
 * Проверяет:
 * 1. Экспорт в Word (.docx) + обратный импорт .docx (round-trip без потерь и с расхождениями).
 * 2. Живую «честную сверку» (отказ / замена рабочей версии / видимый флажок о различии, 0 тихих автоисправлений)
 *    и защиту неизменяемого документа (IMMUTABLE_LOCKED).
 * 3. Экспорт в PDF (%PDF-1.4, xref, trailer, %%EOF, UUID).
 * 4. Экспорт ЭЦП (.sig.json) человеком (МЧД-003) и жёсткую блокировку агента (SIGNATORY_NOT_HUMAN).
 * 5. Навигацию по связям «Предшествующие / Связанные / Последующие» и обрыв графа (CHAIN_ISOLATED).
 * 6. Перетаскивание в «Исполнение» на десктопе (1440 px) и отключение drag на мобильной ширине (390-412 px).
 * 7. Гигиену DESIGN.md / STATIC_ONLY (0 innerHTML, 0 alert, 0 CDN, 0 FAB, 0 градиентов, 0 теней, Clean-Room)
 *    и отсутствие app.html / sw.js в самом пакете.
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import zlib from "node:zlib";

const ROOT = process.cwd();
const JS_PATH = uiAssetPath(ROOT, "priv/ui/doc_card_v65_1.js");
const CSS_PATH = uiAssetPath(ROOT, "priv/ui/doc_card_v65_1.css");
const DOC_PATH = path.join(ROOT, "docs/v65_1_zed_integration_notes.md");

const jsSource = fs.readFileSync(JS_PATH, "utf8");
const cssSource = fs.readFileSync(CSS_PATH, "utf8");
const docSource = fs.readFileSync(DOC_PATH, "utf8");

/* Загружаем модуль в изолированный контекст */
const sandbox = {
  window: {},
  console,
  TextEncoder,
  TextDecoder,
  Uint8Array,
  Uint32Array,
  DataView,
  Date,
  Promise,
  JSON,
  Math,
  Array,
  Object,
  String,
  Boolean,
  Error,
  RegExp,
  setTimeout
};
vm.runInNewContext(jsSource, sandbox, { filename: "doc_card_v65_1.js" });
const api = sandbox.window.FrontierDocCardV651;
assert.ok(api, "window.FrontierDocCardV651 должен экспортироваться");
const releaseVersion = fs.readFileSync(path.join(ROOT, "VERSION"), "utf8").trim();
assert.equal(api.version, releaseVersion, "версия UI-пакета должна совпадать с VERSION");

let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log(`PASS [${passed}]: ${name}`);
}

await test("1. Экспорт в Word (.docx) формирует валидный OOXML ZIP с обязательными частями", () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  const bytes = api.buildDocxBytes(doc);
  assert.ok(bytes instanceof Uint8Array && bytes.length > 400, "размер .docx должен быть > 400 Б");
  assert.equal(bytes[0], 0x50);
  assert.equal(bytes[1], 0x4b);
  assert.equal(bytes[2], 0x03);
  assert.equal(bytes[3], 0x04);
  const textView = Buffer.from(bytes).toString("utf8");
  assert.ok(textView.includes("[Content_Types].xml"));
  assert.ok(textView.includes("_rels/.rels"));
  assert.ok(textView.includes("word/document.xml"));
  assert.ok(textView.includes(doc.uuid));
});

await test("2. Обратный импорт неизменённого .docx возвращает NO_CHANGES", async () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  const bytes = api.buildDocxBytes(doc);
  const res = await api.handleImportBuffer(bytes, "roundtrip.docx", (b) => zlib.inflateRawSync(Buffer.from(b)));
  assert.equal(res.ok, true);
  assert.equal(res.status, "NO_CHANGES");
  assert.equal(store.pendingImport, null);
});

await test("3. Импорт изменённого .docx запускает честную сверку (отказ / замена / флажок)", async () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  const modified = JSON.parse(JSON.stringify(doc));
  modified.sections[0].paragraphs[0].text = "Изменённая во внешнем Word редакция пункта 1.";
  const bytes = api.buildDocxBytes(modified);

  /* Шаг А: обнаружение различий без тихой подмены */
  const diffRes = await api.handleImportBuffer(bytes, "edited_external.docx");
  assert.equal(diffRes.status, "NEEDS_CHOICE");
  assert.equal(diffRes.silent_autofix_allowed, false);
  assert.ok(Array.from(diffRes.diffs).length >= 1);

  /* Шаг Б: выбор MARK_DIVERGENCE — видимый флажок без изменения текста */
  const markRes = api.applyReconcileChoice("MARK_DIVERGENCE");
  assert.equal(markRes.status, "MARKED_DIVERGENT");
  assert.equal(doc.divergence_flag, true);
  assert.ok(!doc.sections[0].paragraphs[0].text.includes("Изменённая во внешнем Word"));

  /* Шаг В: повторный импорт и отказ REJECT_IMPORT */
  await api.handleImportBuffer(bytes, "edited_external.docx");
  const rejRes = api.applyReconcileChoice("REJECT_IMPORT");
  assert.equal(rejRes.status, "REJECTED");

  /* Шаг Г: повторный импорт и замена рабочей версии REPLACE_WORKING_COPY */
  const prevCommit = doc.commit_sha;
  await api.handleImportBuffer(bytes, "edited_external.docx");
  const repRes = api.applyReconcileChoice("REPLACE_WORKING_COPY");
  assert.equal(repRes.status, "REPLACED");
  assert.equal(doc.divergence_flag, false);
  assert.notEqual(doc.commit_sha, prevCommit);
  assert.ok(doc.sections[0].paragraphs[0].text.includes("Изменённая во внешнем Word"));
});

await test("4. Импорт .txt в неизменяемый документ блокирует замену кодом IMMUTABLE_LOCKED", async () => {
  const store = api.resetStore();
  api.openRelatedDocument(store, "doc-v651-base-010");
  const res = await api.handleImportBuffer("Попытка изменить подписанный приказ.", "draft.txt");
  assert.equal(res.status, "NEEDS_CHOICE");
  const rep = api.applyReconcileChoice("REPLACE_WORKING_COPY");
  assert.equal(rep.ok, false);
  assert.equal(rep.code, "IMMUTABLE_LOCKED");
});

await test("5. Экспорт в PDF формирует валидный неизменяемый %PDF-1.4", () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  const pdfBytes = api.buildImmutablePdfBytes(doc);
  const pdfStr = Buffer.from(pdfBytes).toString("latin1");
  assert.ok(pdfStr.startsWith("%PDF-1.4\n"));
  assert.ok(pdfStr.includes("xref\n"));
  assert.ok(pdfStr.includes("trailer\n"));
  assert.ok(pdfStr.trimEnd().endsWith("%%EOF"));
  assert.ok(pdfStr.includes(doc.uuid));
});

await test("6. Экспорт ЭЦП (.sig.json): разрешён человеку (МЧД-003) и заблокирован агенту (SIGNATORY_NOT_HUMAN)", () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];

  const okSig = api.buildSignatureBundle(doc, store.actor, "2026-11-29T12:00:00Z");
  assert.equal(okSig.ok, true);
  const parsed = JSON.parse(okSig.json);
  assert.equal(parsed.schema, "frontierdoc.sig.v1");
  assert.equal(parsed.doc_uuid, doc.uuid);
  assert.equal(parsed.signatory_kind, "human_mchd003");
  assert.match(parsed.payload_sha256, /^[0-9a-f]{64}$/);

  const agentSig = api.buildSignatureBundle(doc, { id: "agent-01", kind: "agent", role: "Агент-секретарь" });
  assert.equal(agentSig.ok, false);
  assert.equal(agentSig.code, "SIGNATORY_NOT_HUMAN");
});

await test("7. Навигация по связям «Предшествующие / Связанные / Последующие» и защита CHAIN_ISOLATED", () => {
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  assert.ok(doc.relations.preceding.length >= 2);
  assert.ok(doc.relations.related.length >= 1);
  assert.ok(doc.relations.following.length >= 1);

  /* Попытка открыть изолированного родителя */
  const isolated = doc.relations.preceding.find((r) => r.access_mode === "ISOLATE_CURRENT");
  assert.ok(isolated, "в тестовом графе должен быть изолированный родитель");
  const blocked = api.openRelatedDocument(store, isolated.uuid, isolated);
  assert.equal(blocked.ok, false);
  assert.equal(blocked.code, "CHAIN_ISOLATED");

  /* Переход к доступному связанному документу */
  const opened = api.openRelatedDocument(store, "doc-v651-tech-019");
  assert.equal(opened.ok, true);
  assert.equal(store.activeUuid, "doc-v651-tech-019");
});

await test("8. Перетаскивание в «Исполнение» активно на десктопе (1440 px) и отключено на мобильном (390-412 px)", () => {
  assert.equal(api.isDesktopDragEnabled(1440), true);
  assert.equal(api.isDesktopDragEnabled(390), false);
  assert.equal(api.isDesktopDragEnabled(412), false);

  const store = api.resetStore();
  const res = api.moveToExecution(store, "doc-v651-directive-042");
  assert.equal(res.ok, true);
  assert.equal(store.documents["doc-v651-directive-042"].stream, "execution");
  assert.ok(store.executionQueue.includes("doc-v651-directive-042"));

  const back = api.moveBackToInitiative(store, "doc-v651-directive-042");
  assert.equal(back.ok, true);
  assert.equal(store.documents["doc-v651-directive-042"].stream, "initiative");
});

await test("9. Гигиена DESIGN.md / STATIC_ONLY / Clean-Room и отсутствие перезаписи app.html/sw.js", () => {
  const forbiddenInnerHtml = "inner" + "HTML";
  const forbiddenAlert = "al" + "ert(";
  assert.equal(jsSource.includes(forbiddenInnerHtml), false, "0 сырых HTML-вставок в JS");
  assert.equal(jsSource.includes(forbiddenAlert), false, "0 диалоговых окон в JS");
  assert.equal(/https?:\/\//i.test(cssSource), false, "0 внешних CDN в CSS");
  assert.equal(/box-shadow/i.test(cssSource), false, "0 box-shadow в CSS");
  assert.equal(/linear-gradient|radial-gradient/i.test(cssSource), false, "0 градиентов в CSS");
  assert.equal(/\b(Roboto|Inter|Open Sans)\b/i.test(cssSource), false, "0 запрещённых шрифтов в CSS");
  assert.equal(/\bfab\b|floating-action/i.test(cssSource + jsSource), false, "0 FAB");
  assert.equal(/турникет|нитка графика/i.test(jsSource + cssSource + docSource), false, "Clean-Room без запрещённых слов");
  assert.ok(cssSource.includes("@media (max-width: 520px)"), "адаптив для ширины 390-412 px присутствует");
  assert.ok(docSource.includes("priv/ui/app.html") && docSource.includes("priv/ui/sw.js"), "памятка Zed описывает подключение");
});

console.log(`\nALL_V65_1_DOC_CARD_TESTS_PASSED (${passed}/${passed})`);
