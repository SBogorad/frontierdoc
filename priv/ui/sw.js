/* FrontierDoc / УКЛАД — Service Worker боевого /app r3-3 (Этап 1 CMS, dev/v0.1.0, ADR-005, ADR-010, ADR-011)
 * В precache включены строго файлы боевого ядра СЭД (0 путей витрины).
 */
const CACHE_NAME = "frontierdoc-sed-core-v0-1-0-r3-3";
const PRECACHE_URLS = [
  "/app",
  "/app/static/tokens.css",
  "/app/static/app_core.js",
  "/app/static/lustre/frontierdoc_ui.js",
  "/app/static/s01_document_card_preview.js",
  "/app/static/s16_process_graph_panel.js"
];

self.addEventListener("install", function (event) {
  event.waitUntil(
    caches.open(CACHE_NAME).then(function (cache) {
      return cache.addAll(PRECACHE_URLS);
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
