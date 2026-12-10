#!/usr/bin/env node
/* Смоук адаптера моста к скомпилированному Gleam-бандлу (v66.0.0).
 *
 * ВАЖНО: это НЕ дифференциальная сетка паритета. Здесь проверяется только то,
 * что адаптер живой и структурно корректен:
 *   1) бандл загружается, engine доступен, версия непустая;
 *   2) адаптер находит все заявленные модули в бандле;
 *   3) на 24 кейсах parity_corpus.json вызов не падает и возвращает
 *      массив нарушений в легаси-формате {regulation_code, clause, description};
 *   4) кейс больших чисел (< 2^53-1) обрабатывается без потери точности.
 *
 * Ожидаемые КОДЫ нарушений здесь не проверяются сознательно: их источник —
 * независимый oracle (скрипт Claude). Иначе проверка была бы круговой
 * («бандл против самого себя»).
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), "..");
const bundleSrc = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/offline_rules.js"), "utf8");
const bridgeSrc = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/docgraph_bridge.js"), "utf8");
const corpus = JSON.parse(fs.readFileSync(path.join(ROOT, "parity_corpus.json"), "utf8"));

const sandbox = { console, TextEncoder, TextDecoder, Uint8Array, Uint32Array, DataView, Date, Math, JSON, Object, Array, String, Number, Boolean, Error, RegExp, Map, Set, Symbol };
sandbox.window = sandbox;
sandbox.globalThis = sandbox;
vm.createContext(sandbox);
vm.runInContext(bundleSrc, sandbox, { filename: "offline_rules.js" });
vm.runInContext(bridgeSrc, sandbox, { filename: "docgraph_bridge.js" });

const R = sandbox.__frontierOfflineRules;
const B = sandbox.FrontierDocGraphBridge;

assert.ok(R, "бандл не экспортирует __frontierOfflineRules");
assert.ok(B, "адаптер не экспортирует FrontierDocGraphBridge");
assert.equal(B.version, "66.0.0");
assert.ok(R.engine_version && R.engine_version.length > 0, "engine_version пуст");
console.log(`PASS 1: engine=${R.engine_version}, modules=${R.module_count}, rules=${R.active_rule_count}`);

const missing = B.modules.filter((m) => typeof R.verifyModule !== "function" || !(R.modules || []).includes(m));
// Сравниваем длину, а не deepStrictEqual: массивы приходят из vm-контекста
// с другим Array.prototype, и строгое сравнение прототипов даёт ложный провал.
assert.equal(missing.length, 0, `адаптер ссылается на отсутствующие модули: ${missing.join(", ")}`);
console.log(`PASS 2: все ${B.modules.length} модулей адаптера присутствуют в бандле`);

function docFromCase(c, overrides = {}) {
  const i = c.input || {};
  return Object.assign(
    {
      doc_id: i.doc_id || `${c.id}-DOC`,
      title: i.title || "Документ",
      body_text: i.body_text || "",
      amount_sesterces: Number(i.amount_sesterces ?? i.amount_rub ?? 0),
      actor_kind: i.actor_kind || "human",
      classification: i.classification || "internal_use",
      parent_doc_id: i.parent_doc_id,
      parent_is_broadcasted: Boolean(i.parent_is_broadcasted),
      evectio_valid: i.evectio_valid !== false,
      payload: { type: i.payload_type || "cui_capacity", util_pct: 70, headway_min: 6 }
    },
    overrides
  );
}

let checked = 0;
for (const c of corpus.cases) {
  const res = B.verifyDocument(docFromCase(c), { role_id: "agrippa", limit_sesterces: 1000000, clearance: 4, is_hq: true }, "human", ["PROV-GALLIA"]);
  assert.ok(Array.isArray(res.violations), `${c.id}: violations должен быть массивом`);
  assert.ok(typeof res.modules_checked === "number", `${c.id}: modules_checked отсутствует`);
  for (const v of res.violations) {
    assert.ok(typeof v.regulation_code === "string", `${c.id}: нет regulation_code`);
    assert.ok(typeof v.description === "string", `${c.id}: нет description`);
  }
  checked += 1;
}
console.log(`PASS 3: ${checked} кейсов корпуса обработаны без исключений, формат нарушений легаси-совместим`);

const big = 9007199254740990; // < 2^53 - 1
const bigRes = B.verifyDocument(
  docFromCase({ id: "E-BIG", input: { title: "Крупный платёж", body_text: "x".repeat(80), amount_sesterces: big } }, {}),
  { role_id: "agrippa", limit_sesterces: 1000000, clearance: 4, is_hq: true },
  "human",
  ["PROV-GALLIA"]
);
assert.ok(Array.isArray(bigRes.violations), "кейс больших чисел не обработан");
const payload = B.toPayload(docFromCase({ id: "E-BIG", input: { amount_sesterces: big } }, {}));
assert.equal(payload.amount_sesterces, big, "потеря точности на сумме < 2^53-1");
console.log(`PASS 4: большие числа сохраняют точность (${big}) на входе адаптера`);

assert.equal(typeof B.verifyGleamFrontiers({ is_hq: false, limit_sesterces: 250000, clearance: 1 }, "ai_agent", docFromCase({ id: "X", input: {} }), []).length, "number");
console.log("PASS 5: легаси-сигнатура verifyGleamFrontiers(role, kind, doc, units) совместима");

console.log("V66_DOCGRAPH_BRIDGE_SMOKE_OK (структурный смоук, НЕ паритет)");