/* FrontierDoc PWA Service Worker (v59.0.2)
 * Версионируемый офлайн-кэш. Статика — Cache-First, навигация — Network-First
 * с откатом на кэшированную оболочку, API-снимки — Network-First с откатом
 * на кэш и маркером X-Frontier-Offline-Cache: 1 (ATK-08: только обезличенные
 * агрегаты /api/state, /api/meetings, /api/vacations). */
const CACHE = "frontierdoc-pwa-v59.0.2";

const PRECACHE = [
  "/app",
  "/app/static/app.js",
  "/app/static/app.css",
  "/app/static/offline_rules.js",
  "/app/static/rule_inspector_panel.js",
  "/app/static/route_studio.js",
  "/app/static/route_studio_zoom.js",
  "/app/static/onboarding_card.js",
  "/app/static/potential_guard.js",
  "/app/static/day_without_routine_panel.js",
  "/app/static/v57_trust_guard.js",
  "/app/static/v57_dogfooding_webrtc_panel.js",
  "/app/static/meeting_cycle_panel.js",
  "/app/static/mps_time_machine.js",
  "/app/static/mps_time_machine_player.js",
  "/app/static/workspace_ia_nav.js",
  "/app/static/offline_shim.js",
  "/app/static/offline_state.json",
  "/app/static/selftest.js",
  "/app/static/sync_settings_panel.js",
  "/app/static/manifest.webmanifest",
  "/app/static/icons/icon.svg",
  "/app/static/icons/icon-192.png",
  "/app/static/icons/icon-512.png",
  "/app/static/board-core/board_core.js",
  "/app/static/board-core/board_core_bg.wasm",
];

const API_PATHS = ["/api/state", "/api/meetings", "/api/vacations"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(PRECACHE)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;

  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  // Статика: Cache-First (быстрый запуск без сети).
  if (url.pathname.startsWith("/app/static/")) {
    event.respondWith(
      caches.match(req).then((cached) =>
        cached ||
        fetch(req).then((res) => {
          if (res.ok) {
            const copy = res.clone();
            caches.open(CACHE).then((cache) => cache.put(req, copy));
          }
          return res;
        })
      )
    );
    return;
  }

  // Навигация: свежая оболочка при сети, при обрыве — кэшированный /app.
  if (req.mode === "navigate") {
    event.respondWith(
      fetch(req)
        .then((res) => {
          if (res.ok) {
            const copy = res.clone();
            caches.open(CACHE).then((cache) => cache.put("/app", copy)).catch(() => {});
          }
          return res;
        })
        .catch(() =>
          caches.match("/app").then(
            (cached) =>
              cached ||
              new Response(
                '<!doctype html><html lang="ru"><meta charset="utf-8">' +
                  "<title>FrontierDoc</title>" +
                  '<body style="font-family:sans-serif;padding:24px">' +
                  "<h1>FrontierDoc</h1><p>Офлайн-оболочка ещё не сохранена. " +
                  "Откройте приложение один раз при наличии сети.</p></body></html>",
                { status: 200, headers: { "Content-Type": "text/html; charset=utf-8" } }
              )
          )
        )
    );
    return;
  }

  // API-снимки: Network-First, при обрыве — кэш + маркер офлайна.
  if (API_PATHS.some((p) => url.pathname === p || url.pathname.startsWith(p + "?"))) {
    event.respondWith(
      fetch(req)
        .then((res) => {
          if (res.ok) {
            const copy = res.clone();
            caches.open(CACHE).then((cache) => cache.put(req, copy));
          }
          return res;
        })
        .catch(() =>
          caches.match(req).then((cached) => {
            if (cached) {
              const headers = new Headers(cached.headers);
              headers.set("X-Frontier-Offline-Cache", "1");
              return new Response(cached.body, { status: 200, headers });
            }
            return new Response(JSON.stringify({ offline: true, documents: [] }), {
              status: 200,
              headers: { "Content-Type": "application/json", "X-Frontier-Offline-Cache": "1" },
            });
          })
        )
    );
  }
});
