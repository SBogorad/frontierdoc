#!/usr/bin/env node
/* v66.0.0 — паритет потолка ИИ-агента (NIST-RBAC-LIMIT): эталон бандла vs мост.
 *
 * Независимый скрипт Claude (parity_graph_180.js) проверяет этот блок отдельно;
 * наш харнесс графа его не покрывает. Тест закрепляет паритет, чтобы замена
 * рукописной verifyGleamFrontiers на FrontierDocGraphBridge не потеряла
 * ограничение суммы для ИИ-агента.
 *
 * Эталон: window.__frontierOfflineRules.verify({...doc, role_id, actor_kind})
 *         → reason_codes.includes("NIST-RBAC-LIMIT")
 * Проверяемый: window.FrontierDocGraphBridge.verifyGleamFrontiers(role, kind, doc, units)
 */
import assert from "node:assert/strict";
import { uiAssetPath } from "./ui_asset_resolver.mjs";
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";

const ROOT = process.argv[2] && !process.argv[2].startsWith("--") ? process.argv[2] : ".";
const bundleSrc = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/offline_rules.js"), "utf8");
const bridgeSrc = fs.readFileSync(uiAssetPath(ROOT, "priv/ui/docgraph_bridge.js"), "utf8");

const sb = { console, TextEncoder, TextDecoder, Uint8Array, Uint32Array, DataView, Date, Math, JSON, Object, Array, String, Number, Boolean, Error, RegExp, Map, Set, Symbol };
sb.window = sb;
sb.globalThis = sb;
vm.createContext(sb);
vm.runInContext(bundleSrc, sb, { filename: "offline_rules.js" });
vm.runInContext(bridgeSrc, sb, { filename: "docgraph_bridge.js" });

const engine = sb.__frontierOfflineRules;
const bridge = sb.FrontierDocGraphBridge;
assert.ok(engine && typeof engine.verify === "function", "бандл не экспортирует verify()");
assert.ok(bridge, "мост не загружен");

const AMOUNTS = [100000, 100001, 300000, 500000, 500001];
const role = { is_hq: true, limit_sesterces: 1e9, clearance: 4, role_id: "caesar" };
let mismatches = 0;

for (const amount of AMOUNTS) {
  const doc = {
    doc_id: "DOC-0001",
    title: "Нормальный заголовок документа",
    body_text: "x".repeat(60),
    amount_sesterces: amount,
    evectio_valid: true,
    classification: "open",
    payload: { type: "cim_consignment", axle_x10: 200, is_rid: false, un_code: "" }
  };
  const refBlocked = engine
    .verify({ ...doc, role_id: role.role_id, actor_kind: "ai_agent" })
    .reason_codes.includes("NIST-RBAC-LIMIT");
  const bridgeBlocked = bridge
    .verifyGleamFrontiers(role, "ai_agent", doc, ["PROV-GALLIA"])
    .some((v) => v.regulation_code === "NIST-RBAC-LIMIT");

  if (refBlocked !== bridgeBlocked) {
    mismatches += 1;
    console.error(`DIFF amount=${amount} ref=${refBlocked} bridge=${bridgeBlocked}`);
  }
}

assert.equal(mismatches, 0, `потолок ИИ-агента: расхождений ${mismatches} из ${AMOUNTS.length}`);
console.log(`V66_AI_CAP_PARITY_OK (${AMOUNTS.length}/${AMOUNTS.length}, NIST-RBAC-LIMIT)`);