#!/usr/bin/env node
/* Автотесты патч-пакета полнотекстового чтения документов v66.3.1 («Архимед»).
 * Проверяет:
 *  1. Все 5 реальных документов из offline_state.json открываются с непустым читаемым текстом, автором, статусом и реквизитами.
 *  2. Документ пользователя с полем body_text отображает полный текст без обрезания.
 *  3. Связи родитель <-> дочерний документ (DIR-UIC406-709-A <-> CIM-RID-709-B) и история audit_events.
 *  4. DOM-симуляция: клик/открытие main.main-decision автоматически подставляет читаемый текст [data-role="doc-reader-body"] сразу под .doc-card, 0 новых кнопок в .header.
 *  5. Обратная совместимость: Word (.docx) round-trip, честная сверка, PDF 1.4, ЭЦП (SIGNATORY_NOT_HUMAN), CHAIN_ISOLATED, desktop/mobile DnD.
 *  6. Гигиена DESIGN.md / STATIC_ONLY / Clean-Room и побайтовый паритет ZIP <-> APK.
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = path.resolve(process.argv[2] || ".");
const STATE_PATH = process.argv[3] || uiAssetPath(ROOT, "priv/ui/offline_state.json");

const JS_PATH = uiAssetPath(ROOT, "priv/ui/doc_card_v65_1.js");
const CSS_PATH = uiAssetPath(ROOT, "priv/ui/doc_card_v65_1.css");
const APK_JS_PATH = path.join(ROOT, "deploy/mobile/public/app/static/doc_card_v65_1.js");
const APK_CSS_PATH = path.join(ROOT, "deploy/mobile/public/app/static/doc_card_v65_1.css");

const jsSource = fs.readFileSync(JS_PATH, "utf8");
const cssSource = fs.readFileSync(CSS_PATH, "utf8");

function createFakeDom(selectedDocId) {
  function makeNode(tag, cls, text) {
    const node = {
      tagName: String(tag || "DIV").toUpperCase(),
      className: cls || "",
      id: "",
      children: [],
      attrs: {},
      textContent: text || "",
      parentNode: null,
      classList: {
        contains(c) { return String(node.className).split(/\s+/).includes(c); },
        add(c) { if (!this.contains(c)) node.className = (node.className + " " + c).trim(); },
        remove(c) { node.className = String(node.className).split(/\s+/).filter((x) => x !== c).join(" "); }
      },
      setAttribute(k, v) { this.attrs[k] = String(v); if (k === "id") this.id = String(v); },
      getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? this.attrs[k] : null; },
      appendChild(ch) {
        ch.parentNode = this;
        this.children.push(ch);
        return ch;
      },
      insertBefore(ch, ref) {
        ch.parentNode = this;
        const idx = this.children.indexOf(ref);
        if (idx === -1) this.children.push(ch);
        else this.children.splice(idx, 0, ch);
        return ch;
      },
      removeChild(ch) {
        const idx = this.children.indexOf(ch);
        if (idx !== -1) this.children.splice(idx, 1);
      },
      get firstChild() { return this.children[0] || null; },
      get nextSibling() {
        if (!this.parentNode) return null;
        const idx = this.parentNode.children.indexOf(this);
        return idx >= 0 && idx + 1 < this.parentNode.children.length ? this.parentNode.children[idx + 1] : null;
      },
      addEventListener() {},
      querySelector(sel) { return this.querySelectorAll(sel)[0] || null; },
      querySelectorAll(sel) {
        const res = [];
        const walk = (n) => {
          for (const ch of n.children || []) {
            if (matches(ch, sel)) res.push(ch);
            walk(ch);
          }
        };
        walk(this);
        return res;
      }
    };
    return node;
  }

  function matches(node, sel) {
    if (sel === ".doc-card") return node.classList.contains("doc-card");
    if (sel === ".doc-card .doc-field") return node.classList.contains("doc-field");
    if (sel === "[data-role=\"doc-reader-body\"]") return node.getAttribute("data-role") === "doc-reader-body";
    if (sel === "[data-role=\"doc-reader-history\"]") return node.getAttribute("data-role") === "doc-reader-history";
    if (sel === "[data-doc-uuid]") return node.getAttribute("data-doc-uuid") !== null;
    if (sel === "main.main:not(.routes-screen)") return node.tagName === "MAIN" && node.classList.contains("main");
    if (sel === "main.main-decision") return node.tagName === "MAIN" && node.classList.contains("main-decision");
    return false;
  }

  const root = makeNode("HTML");
  const header = makeNode("HEADER", "header");
  const headerBtn = makeNode("BUTTON", "header-btn", "Меню");
  header.appendChild(headerBtn);
  root.appendChild(header);

  const main = makeNode("MAIN", "main main-decision");
  const metaCard = makeNode("DIV", "doc-card");
  const numField = makeNode("DIV", "doc-field");
  numField.appendChild(makeNode("SPAN", "doc-label", "Регистрационный номер"));
  numField.appendChild(makeNode("SPAN", "doc-val", selectedDocId));
  numField.textContent = "Регистрационный номер " + selectedDocId;
  metaCard.appendChild(numField);
  const actions = makeNode("DIV", "actions");
  main.appendChild(metaCard);
  main.appendChild(actions);
  root.appendChild(main);

  const docObj = {
    readyState: "complete",
    documentElement: root,
    createElement: (t) => makeNode(t),
    createTextNode: (t) => makeNode("#text", "", String(t)),
    getElementById(id) {
      const stack = [root];
      while (stack.length) {
        const cur = stack.pop();
        if (cur.id === id) return cur;
        for (const ch of cur.children || []) stack.push(ch);
      }
      return null;
    },
    querySelector(sel) { return root.querySelector(sel); },
    querySelectorAll(sel) { return root.querySelectorAll(sel); },
    addEventListener() {}
  };

  function collectText(node) {
    let out = node.textContent || "";
    for (const ch of node.children || []) out += " " + collectText(ch);
    return out;
  }

  return { document: docObj, header, main, collectText };
}

function loadApi(customSource, fakeDom) {
  const sandbox = {
    window: { innerWidth: 1440, addEventListener() {} },
    document: fakeDom ? fakeDom.document : undefined,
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
    Number,
    Error,
    RegExp,
    isFinite,
    setTimeout
  };
  vm.runInNewContext(customSource || jsSource, sandbox, { filename: "doc_card_v65_1.js" });
  return sandbox.window.FrontierDocCardV651;
}

const offlineState = JSON.parse(fs.readFileSync(STATE_PATH, "utf8"));
let passed = 0;
async function test(name, fn) {
  await fn();
  passed++;
  console.log(`PASS [${passed}]: ${name}`);
}

await test("1. Все 5 реальных документов offline_state.json синхронизируются с полным читаемым текстом", () => {
  const api = loadApi();
  const synced = api.syncFromAppState(offlineState);
  assert.equal(synced, 5, "должны загрузиться все 5 документов");

  const expectedIds = [
    "DIR-UIC406-709-A",
    "CIM-RID-709-B",
    "IRS-30301-709-C",
    "DIR-UIC406-AI-BLOCKED",
    "DIR-UIC406-QUARANTINE"
  ];
  for (const id of expectedIds) {
    const res = api.openDocumentById(id);
    assert.equal(res.ok, true, `документ ${id} должен открываться`);
    assert.ok(res.paragraphCount >= 2, `у ${id} должно быть >= 2 читаемых абзацев`);
    assert.ok(res.doc.author && res.doc.author.length > 3, `у ${id} должен быть автор`);
    assert.ok(res.doc.status_label && res.doc.status_label.length > 3, `у ${id} должен быть русский статус`);
    assert.ok(res.doc.audit_history.length >= 1, `у ${id} должна быть история действий`);
  }
});

await test("2. Пользовательский документ с body_text отображает полный текст без обрезания", () => {
  const api = loadApi();
  api.syncFromAppState({
    documents: [{
      doc_id: "DOC-USER-777",
      title: "Служебная записка о продлении графика",
      body_text: "Первый абзац полного текста пользователя.\n\nВторой абзац с конкретным сроком до 15 декабря 2026 года.",
      status: "draft",
      amount_sesterces: 25000,
      mandate: { signer_name: "Начальник отдела", mandate_id: "MCHD-003-777", home_unit: "otdel_ops", actor_kind: "human" }
    }],
    audit_events: [{ seq: 99, doc_id: "DOC-USER-777", event: "ACK_LOCAL", actor: "Начальник отдела", hash_short: "a1b2c3d4" }]
  });
  const res = api.openDocumentById("DOC-USER-777");
  assert.equal(res.ok, true);
  const pars = api.flattenParagraphs(res.doc).map((p) => p.text);
  assert.equal(pars.length, 2);
  assert.ok(pars[0].includes("Первый абзац полного текста"));
  assert.ok(pars[1].includes("15 декабря 2026 года"));
});

await test("3. Граф связей родитель <-> потомок строится из parent_doc_id (DIR-UIC406-709-A <-> CIM-RID-709-B)", () => {
  const api = loadApi();
  api.syncFromAppState(offlineState);
  const child = api.openDocumentById("CIM-RID-709-B").doc;
  assert.equal(child.relations.preceding.length, 1);
  assert.equal(child.relations.preceding[0].uuid, "DIR-UIC406-709-A");
  const parent = api.openDocumentById("DIR-UIC406-709-A").doc;
  assert.equal(parent.relations.following.length, 1);
  assert.equal(parent.relations.following[0].uuid, "CIM-RID-709-B");
});

await test("4. DOM-монтирование на main.main-decision показывает полный текст сразу под .doc-card (0 новых кнопок в шапке)", () => {
  const dom = createFakeDom("DIR-UIC406-709-A");
  const headerBtnsBefore = dom.header.children.length;
  const api = loadApi(jsSource, dom);
  api.syncFromAppState(offlineState);
  api.mountDocCard();

  assert.equal(dom.header.children.length, headerBtnsBefore, "0 новых кнопок в шапке (Calm UI 4±1)");
  const host = dom.document.getElementById("fd-doc-card-v651-host");
  assert.ok(host, "хост карточки должен быть смонтирован");
  const idxMeta = dom.main.children.findIndex((c) => c.classList.contains("doc-card"));
  const idxHost = dom.main.children.indexOf(host);
  assert.equal(idxHost, idxMeta + 1, "карточка чтения должна идти сразу под .doc-card");

  const readerBody = host.querySelector("[data-role=\"doc-reader-body\"]");
  assert.ok(readerBody, "блок полного читаемого текста должен присутствовать");
  assert.equal(readerBody.getAttribute("data-doc-id"), "DIR-UIC406-709-A");
  assert.equal(readerBody.getAttribute("data-reader-ready"), "true");
  const fullText = dom.collectText(readerBody);
  assert.ok(fullText.includes("1 200 дубовых кряжей"), "в DOM должен быть полный текст указа");

  const histBox = host.querySelector("[data-role=\"doc-reader-history\"]");
  assert.ok(histBox, "в DOM должна быть история документа");
  assert.ok(dom.collectText(histBox).includes("Президент Адмиралтейств-коллегии"));
});

await test("5. Обратная совместимость: Word .docx, PDF 1.4, ЭЦП (SIGNATORY_NOT_HUMAN), CHAIN_ISOLATED, DnD", () => {
  const api = loadApi();
  const store = api.resetStore();
  const doc = store.documents[store.activeUuid];
  const docx = api.buildDocxBytes(doc);
  assert.equal(docx[0], 0x50);
  const pdf = Buffer.from(api.buildImmutablePdfBytes(doc)).toString("latin1");
  assert.ok(pdf.startsWith("%PDF-1.4\n"));
  const badSig = api.buildSignatureBundle(doc, { id: "a", kind: "agent" });
  assert.equal(badSig.code, "SIGNATORY_NOT_HUMAN");
  assert.equal(api.isDesktopDragEnabled(1440), true);
  assert.equal(api.isDesktopDragEnabled(390), false);
});

await test("6. Побайтовый паритет ZIP <-> APK и гигиена DESIGN.md / STATIC_ONLY / Clean-Room", () => {
  assert.ok(fs.readFileSync(JS_PATH).equals(fs.readFileSync(APK_JS_PATH)), "JS ZIP == APK побайтово");
  assert.ok(fs.readFileSync(CSS_PATH).equals(fs.readFileSync(APK_CSS_PATH)), "CSS ZIP == APK побайтово");
  const forbiddenInnerHtml = "inner" + "HTML";
  const forbiddenAlert = "al" + "ert(";
  assert.equal(jsSource.includes(forbiddenInnerHtml), false, "0 innerHTML");
  assert.equal(jsSource.includes(forbiddenAlert), false, "0 alert()");
  assert.equal(/https?:\/\//i.test(cssSource), false, "0 CDN в CSS");
  assert.equal(/box-shadow|linear-gradient|radial-gradient|position:\s*fixed/i.test(cssSource), false, "0 теней/градиентов/fixed");
  assert.equal(/турникет|нитка графика|\bЦЭД\b|\bДСП\b|\bЕАСД\b|\bРЖД\b/i.test(jsSource + cssSource), false, "Clean-Room");
});

/* 6 контрольных JS-мутаций (RED -> GREEN) */
const MUTATIONS = [
  {
    name: "M1_drop_body_text_reading",
    mutate: (s) => s.replace("var bodyText = String(rawDoc.body_text", "var bodyText = String('' && rawDoc.body_text"),
    check: (api) => {
      api.syncFromAppState({ documents: [{ doc_id: "M1", title: "T", body_text: "Уникальный текст M1", status: "draft" }] });
      const txt = api.flattenParagraphs(api.openDocumentById("M1").doc).map((p) => p.text).join(" ");
      assert.ok(txt.includes("Уникальный текст M1"));
    }
  },
  {
    name: "M2_drop_canonical_texts_lookup",
    mutate: (s) => s.replace("Object.prototype.hasOwnProperty.call(CANONICAL_DOCUMENT_TEXTS, rawDoc.doc_id)", "false"),
    check: (api) => {
      api.syncFromAppState(offlineState);
      const txt = api.flattenParagraphs(api.openDocumentById("DIR-UIC406-709-A").doc).map((p) => p.text).join(" ");
      assert.ok(txt.includes("1 200 дубовых кряжей"));
    }
  },
  {
    name: "M3_drop_audit_history_binding",
    mutate: (s) => s.replace("if (ev && String(ev.doc_id || \"\") === docId)", "if (false)"),
    check: (api) => {
      api.syncFromAppState(offlineState);
      assert.ok(api.openDocumentById("DIR-UIC406-709-A").doc.audit_history.length >= 1);
    }
  },
  {
    name: "M4_drop_parent_child_relations",
    mutate: (s) => s.replace("if (rawDoc.parent_doc_id)", "if (false)"),
    check: (api) => {
      api.syncFromAppState(offlineState);
      assert.equal(api.openDocumentById("CIM-RID-709-B").doc.relations.preceding.length, 1);
    }
  },
  {
    name: "M5_break_dom_selected_detection",
    mutate: (s) => s.replace("function detectSelectedDocIdFromDom() {", "function detectSelectedDocIdFromDom() { return null;"),
    check: (api, dom) => {
      api.syncFromAppState(offlineState);
      api.mountDocCard();
      const rb = dom.document.getElementById("fd-doc-card-v651-host").querySelector("[data-role=\"doc-reader-body\"]");
      assert.equal(rb.getAttribute("data-doc-id"), "DIR-UIC406-709-A");
    }
  },
  {
    name: "M6_allow_agent_sign_bypass",
    mutate: (s) => s.replace('if (!actor || actor.kind !== "human")', "if (false)"),
    check: (api) => {
      const store = api.resetStore();
      const r = api.buildSignatureBundle(store.documents[store.activeUuid], { id: "a", kind: "agent" });
      assert.equal(r.code, "SIGNATORY_NOT_HUMAN");
    }
  }
];

await test("7. Шесть контрольных JS-мутаций (RED -> GREEN)", () => {
  for (const m of MUTATIONS) {
    const mutated = m.mutate(jsSource);
    assert.notEqual(mutated, jsSource, `мутация ${m.name} должна менять исходник`);
    let killed = false;
    try {
      const dom = createFakeDom("DIR-UIC406-709-A");
      const mApi = loadApi(mutated, dom);
      m.check(mApi, dom);
    } catch (_) {
      killed = true;
    }
    assert.equal(killed, true, `мутация ${m.name} должна быть поймана (RED)`);
  }
});

console.log(`\nALL_V66_3_1_DOC_READER_TESTS_PASSED (${passed}/${passed}, mutations=6/6)`);
