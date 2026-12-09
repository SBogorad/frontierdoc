/* FrontierDoc PWA Service Worker (v0.1.0)
 * Версионируемый офлайн-кэш. Статика — Cache-First, навигация — Network-First
 * с откатом на кэшированную оболочку, API-снимки — Network-First с откатом
 * на кэш и маркером X-Frontier-Offline-Cache: 1 (ATK-08: только обезличенные
 * агрегаты /api/state, /api/meetings, /api/vacations). */
const CACHE = "frontierdoc-pwa-v0.1.0";

const PRECACHE = [
  "/app",
  "/app/static/app.js",
  "/app/static/app.css",
  "/app/static/offline_rules.js",
  "/app/static/rule_inspector_panel.js",
  "/app/static/route_studio.js",
  "/app/static/route_studio_zoom.js",
  "/app/static/mps_monte_carlo_profiles_v62.json",
  "/app/static/initiative_v63_panel.js",
  "/app/static/potential_guard.js",
  "/app/static/day_without_routine_panel.js",
  "/app/static/v57_trust_guard.js",
  "/app/static/v57_dogfooding_webrtc_panel.js",
  "/app/static/meeting_cycle_panel.js",
  "/app/static/mps_time_machine.js",
  "/app/static/mps_time_machine_player.js",
  "/app/static/mps_living_history_v64.js",
  "/app/static/imperial_showcase_texts_v64.json",
  "/app/static/imperial_showcase_dare_v64.json",
  "/app/static/mps_graph_topology_v64.json",
  "/app/static/workspace_ia_nav.js",
  "/app/static/merkle_journal_panel.js",
  "/app/static/error_probe.js",
  "/app/static/kya_indicator.js",
  "/app/static/layer2_v65_workspace_panel.js",
  "/app/static/doc_card_v65_1.css",
  "/app/static/doc_card_v65_1.js",
  "/app/static/assistant_gate_v66_panel.js",
  "/app/static/code_literals_v66.js",
  "/app/static/ai_firewall_tco_widget.js",
  "/app/static/tabel_cabinet_v64_3.js",
  "/app/static/correspondence_by_rank_v64_3.json",
  "/app/static/first_run_onboarding.js",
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
  "/app/static/docgraph_bridge.js",
  "/app/static/historical_bpmn_canvas_v66_5.js",
  "/app/static/s01_context_bridge.js",
  "/app/static/messaging_panel_v0_1_0.js",,
  '/app/static/imperial_year_1885_panel_v0_2.js'
];

// P1 privacy hardening (#189 п. 5.6): чувствительные /api/* ответы не кэшируются в открытом Cache Storage.

// v0.1.0 (Aegis #342, раздел 5): владелец застрял на устаревшем кэше v58.
// Причина была не в «лишних» файлах PRECACHE, а в отсутствии инвалидации:
// статика отдавалась Cache-First без обновления, и обновлённые файлы не
// попадали в кэш, пока пользователь сам не чистил хранилище.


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

// Сообщаем странице, что управлять ею стал новый Service Worker.
// Сама перезагрузка выполняется на странице (priv/ui/sw_register.js):
// Service Worker не может перезагрузить вкладку сам.
self.addEventListener("message", (event) => {
  if (event.data && event.data.type === "SKIP_WAITING") self.skipWaiting();
});

self.addEventListener("fetch", (event) => {
  const req = event.request;
  if (req.method !== "GET") return;

  const url = new URL(req.url);
  if (url.origin !== self.location.origin) return;

  // Статика: Stale-While-Revalidate. Из кэша отдаём сразу (быстрый запуск без сети),
  // но в фоне обновляем запись из сети — так новая версия файла доезжает без
  // ручной очистки хранилища. В автономе fetch просто падает, кэш остаётся.
  if (url.pathname.startsWith("/app/static/")) {
    event.respondWith(
      caches.open(CACHE).then(async (cache) => {
        const cached = await cache.match(req);
        const network = fetch(req)
          .then((res) => {
            if (res && res.ok) cache.put(req, res.clone());
            return res;
          })
          .catch(() => null);
        return cached || network.then((r) => r || Response.error());
      })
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


});
