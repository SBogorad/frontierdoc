/* УКЛАД (FrontierDoc) — Внешний модульный загрузчик Lustre 5 (CSP-совместимый, без inline-скриптов).
 * Загружает /app/static/lustre/build_manifest.json (с отказоустойчивым fallback на /app/static/lustre/frontierdoc_ui.js),
 * монтирует #fd-lustre-root и безусловно скрывает legacy-панели (Oma A1: legacy_visible=0).
 */

const MANIFEST_URL = "/app/static/lustre/build_manifest.json";
const FALLBACK_BUNDLE_URL = "/app/static/lustre/frontierdoc_ui.js";

function hideLegacyShellsIfMounted() {
  if (typeof document === "undefined") return false;
  const root = document.getElementById("fd-lustre-root");
  if (!root) return false;
  const hasMountedApp =
    root.childElementCount > 0 ||
    (root.childNodes && root.childNodes.length > 0 && Boolean(root.querySelector("[data-app]")));
  if (!hasMountedApp) return false;

  const legacyNodes = document.querySelectorAll(".fd-legacy-shell, [data-legacy='1']");
  for (const el of legacyNodes) {
    el.classList.add("fd-hidden");
    el.setAttribute("hidden", "");
    el.setAttribute("aria-hidden", "true");
  }
  document.documentElement.dataset.lustreMounted = "1";
  return true;
}

async function resolveBundleUrl() {
  try {
    const resp = await fetch(MANIFEST_URL, { cache: "no-store" });
    if (resp.ok) {
      const manifest = await resp.json();
      if (
        manifest &&
        typeof manifest.versioned_path === "string" &&
        manifest.versioned_path.startsWith("/app/static/lustre/")
      ) {
        return manifest.versioned_path;
      }
    }
  } catch (_err) {
    // Fallback на стабильный путь /app/static/lustre/frontierdoc_ui.js
  }
  return FALLBACK_BUNDLE_URL;
}

async function bootLustre() {
  if (typeof document === "undefined") return;
  const root = document.getElementById("fd-lustre-root");
  if (!root) return;

  let observer = null;
  if (typeof MutationObserver === "function") {
    observer = new MutationObserver(() => {
      if (hideLegacyShellsIfMounted() && observer) {
        observer.disconnect();
        observer = null;
      }
    });
    observer.observe(root, { childList: true, subtree: true });
  }

  const bundleUrl = await resolveBundleUrl();
  try {
    await import(bundleUrl);
  } catch (_err) {
    if (bundleUrl !== FALLBACK_BUNDLE_URL) {
      await import(FALLBACK_BUNDLE_URL);
    } else {
      throw _err;
    }
  }

  if (hideLegacyShellsIfMounted() && observer) {
    observer.disconnect();
    observer = null;
  }
}

bootLustre();
