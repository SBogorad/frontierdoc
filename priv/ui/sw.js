/* FrontierDoc / УКЛАД — Service Worker боевого /app r2 (dev/v0.1.0, ADR-005, ADR-010)
 * В precache включены строго файлы боевого ядра СЭД (0 путей витрины).
 */
const CACHE_NAME = "frontierdoc-sed-core-v0-1-0-r2";
const PRECACHE = [
  "/app",
  "/app/static/tokens.css",
  "/app/static/app_core.js",
  "/app/static/doc_card_v65_1.js",
  "/app/static/s01_document_card_preview.js",
  "/app/static/s16_process_graph_panel.js",
  "/app/static/s01_context_bridge.js",
  "/app/static/error_probe.js",
  "/app/static/offline_rules.js",
  "/app/static/docgraph_bridge.js",
  "/app/static/assistant_gate_v66_panel.js",
  "/app/static/messaging_panel_v0_1_0.js",
  "/app/static/ai_firewall_tco_widget.js",
  "/app/static/tabel_cabinet_v64_3.js",
  "/app/static/kya_indicator.js",
  "/app/static/layer2_v65_workspace_panel.js",
  "/app/static/historical_bpmn_canvas_v66_5.js",
  "/app/static/mps_monte_carlo_profiles_v62.json"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME).then(function (cache) {
      return cache.addAll(PRECACHE);
    })
  );
});

self.addEventListener("activate", function (event) {
  event.waitUntil(
    caches.keys().then(function (keys) {
      return Promise.all(
        keys.filter(function (k) { return k !== CACHE_NAME; }).map(function (k) { return caches.delete(k); })
      );
    })
  );
});

self.addEventListener("fetch", function (event) {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  if (url.pathname.startsWith("/api/")) return;
  event.respondWith(
    fetch(event.request).catch(function () {
      return caches.match(event.request);
    })
  );
});
