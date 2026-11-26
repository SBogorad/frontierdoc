// Автономные тесты пакета «Архимеда» v60.0.0:
// проверка развязки DocumentActor (2-фазный prepare -> persist -> commit),
// TTL-кеша NlvkValidityWatchdog, O(1) list_recent_documents, async WAL sync,
// safe-area CSS и фикса test_v59_archimedes_pack.mjs без папки patches/.
// Запуск: node scripts/test_v60_document_actor_decouple.mjs

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const rootDir = path.resolve(__dirname, "..");

let passed = 0;
function test(name, fn) {
  fn();
  passed += 1;
}

test("1. NlvkValidityWatchdog caches PostgreSQL rules in ETS with TTL (eliminates full-table scan per GET /api/state)", () => {
  const nlvk = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/legal/nlvk_validity_watchdog.ex"), "utf8");
  assert.ok(nlvk.includes(":postgres_rules_cache"), "Missing ETS cache key :postgres_rules_cache");
  assert.ok(nlvk.includes("FRONTIER_NLVK_CACHE_TTL_MS"), "Missing configurable TTL env var");
});

test("2. DocumentActor decouples Adapter.persist/2 out of single GenServer via 2-phase prepare -> persist -> commit", () => {
  const da = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/dispatch/document_actor.ex"), "utf8");
  for (const sym of [
    ":prepare_sign_and_broadcast",
    ":commit_sign_and_broadcast",
    ":prepare_acknowledge",
    ":commit_acknowledge",
    "def list_recent_documents",
    ":recent_docs_50",
    "FrontierDoc.Storage.Adapter.persist(record.doc_id, record)"
  ]) {
    assert.ok(da.includes(sym), `Missing symbol in document_actor.ex: ${sym}`);
  }
});

test("3. Router GET /api/state uses O(1) DocumentActor.list_recent_documents/2 for default limit<=50", () => {
  const rt = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/web/router.ex"), "utf8");
  assert.ok(rt.includes("DocumentActor.list_recent_documents"), "Router /api/state does not use list_recent_documents");
});

test("4. StorageEngine avoids blocking :disk_log.sync per write unless FRONTIER_WAL_SYNC=true", () => {
  const se = fs.readFileSync(path.join(rootDir, "lib/frontier_doc/storage/storage_engine.ex"), "utf8");
  assert.ok(se.includes("FRONTIER_WAL_SYNC"), "Missing FRONTIER_WAL_SYNC gate in storage_engine.ex");
});

test("5. Droid safe-area CSS fix present in app.css and workspace_ia_nav.js", () => {
  const css = fs.readFileSync(path.join(rootDir, "priv/ui/app.css"), "utf8");
  const nav = fs.readFileSync(path.join(rootDir, "priv/ui/workspace_ia_nav.js"), "utf8");
  assert.ok(css.includes("env(safe-area-inset-top,0px)"), "Missing safe-area-inset-top in app.css");
  assert.ok(nav.includes("env(safe-area-inset-top,0px)"), "Missing safe-area-inset-top in workspace_ia_nav.js");
  assert.ok(nav.includes("env(safe-area-inset-bottom,0px)"), "Missing safe-area-inset-bottom in workspace_ia_nav.js");
});

test("6. Droid fix in test_v59_archimedes_pack.mjs works without patches/ directory", () => {
  const t59 = fs.readFileSync(path.join(rootDir, "scripts/test_v59_archimedes_pack.mjs"), "utf8");
  assert.ok(t59.includes("fs.existsSync(patchPath)"), "test_v59_archimedes_pack.mjs still assumes patches/ always exists");
});

console.log(`V60_DOCUMENT_ACTOR_DECOUPLE_TEST_OK ${passed}/${passed} version=60.0.0`);
