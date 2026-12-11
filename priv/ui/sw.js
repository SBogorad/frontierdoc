/* FrontierDoc / УКЛАД — Service Worker боевого /app r3-4 (Этап 1 CMS + Lustre 5, dev/v0.1.0, ADR-005, ADR-010, ADR-012)
 * Политика ADR-012 §3.1/§4:
 * - /api/*, /live/*, корневой HTML /app и /app/static/lustre/build_manifest.json — строго network-only (без кэша).
 * - /app/static/lustre/frontierdoc_ui.js (?v=<sha256_12>) и статика ядра — network-first.
 * - 0 путей исторической витрины в precache.
 */
const CACHE_NAME = "frontierdoc-sed-core-v0-1-0-r3-4";
const PRECACHE_URLS = [
  "/app/static/tokens.css",
  "/app/static/app_core.js",
  "/app/static/cms_auth_panel.js",
  "/app/static/cms_groups_admin_panel.js",
  "/app/static/s01_document_editor_panel.js",
  "/app/static/personal_ai_assistant_widget.js",
  "/app/static/s01_document_card_preview.js",
  "/app/static/s16_process_graph_panel.js",
  "/app/static/lustre_boot.js"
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
  if (url.pathname.startsWith("/live/")) return;
  if (url.pathname === "/app" || url.pathname === "/app/") return;
  if (url.pathname === "/app/static/lustre/build_manifest.json") return;
  event.respondWith(
    fetch(event.request).catch(function () {
      return caches.match(event.request);
    })
  );
});
