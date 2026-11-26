/* FrontierDoc v59.0.1 — Crisp Vector Zoom, Pan, Pinch & Fullscreen for Process SVG (Clean-Room, MIT)
 * Zero dependencies. Manipulates SVG viewBox directly so text stays razor-sharp up to 300% zoom.
 * Never mutates Lustre-managed DOM nodes; attaches toolbar only to dedicated route studio SVG host.
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.FrontierRouteZoom = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  const MIN_ZOOM = 0.5;
  const MAX_ZOOM = 3.0;
  const STEP = 0.25;

  function clampZoom(z) {
    const n = Number(z);
    if (!Number.isFinite(n)) return 1.0;
    return Math.round(Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, n)) * 100) / 100;
  }

  function computeViewBox(baseVb, zoom, panX, panY) {
    const z = clampZoom(zoom);
    const w = Math.round((baseVb.w / z) * 100) / 100;
    const h = Math.round((baseVb.h / z) * 100) / 100;
    const cx = baseVb.x + baseVb.w / 2 + (Number(panX) || 0);
    const cy = baseVb.y + baseVb.h / 2 + (Number(panY) || 0);
    const x = Math.round((cx - w / 2) * 100) / 100;
    const y = Math.round((cy - h / 2) * 100) / 100;
    return { x, y, w, h, zoom: z, attr: `${x} ${y} ${w} ${h}` };
  }

  function parseViewBox(svgEl) {
    const raw = (svgEl && svgEl.getAttribute && svgEl.getAttribute("viewBox")) || "0 0 960 420";
    const parts = raw.trim().split(/[\s,]+/).map(Number);
    if (parts.length === 4 && parts.every(Number.isFinite)) {
      return { x: parts[0], y: parts[1], w: parts[2], h: parts[3] };
    }
    return { x: 0, y: 0, w: 960, h: 420 };
  }

  function attachZoomController(svgEl, toolbarHost) {
    if (!svgEl || svgEl.dataset.fdZoomAttached === "1") return null;
    svgEl.dataset.fdZoomAttached = "1";
    const baseVb = parseViewBox(svgEl);
    let zoom = 1.0;
    let panX = 0;
    let panY = 0;
    let dragging = false;
    let lastX = 0;
    let lastY = 0;
    let pinchStartDist = 0;
    let pinchStartZoom = 1.0;

    svgEl.style.touchAction = "none";
    svgEl.style.cursor = "grab";

    function apply() {
      const vb = computeViewBox(baseVb, zoom, panX, panY);
      svgEl.setAttribute("viewBox", vb.attr);
      if (labelEl) labelEl.textContent = `${Math.round(vb.zoom * 100)}%`;
      return vb;
    }

    function zoomBy(delta) {
      zoom = clampZoom(zoom + delta);
      return apply();
    }

    function reset() {
      zoom = 1.0;
      panX = 0;
      panY = 0;
      return apply();
    }

    let labelEl = null;
    if (toolbarHost && typeof document !== "undefined") {
      const bar = document.createElement("div");
      bar.className = "fd-svg-zoom-bar";
      bar.style.cssText =
        "display:flex;gap:6px;align-items:center;flex-wrap:wrap;margin:6px 0;font:600 13px/1.2 system-ui,sans-serif;";

      const mkBtn = (txt, title, onClick) => {
        const b = document.createElement("button");
        b.type = "button";
        b.textContent = txt;
        b.title = title;
        b.style.cssText =
          "padding:5px 10px;border:1px solid #cbd5e1;border-radius:6px;background:#fff;color:#0f172a;cursor:pointer;";
        b.addEventListener("click", onClick);
        return b;
      };

      labelEl = document.createElement("span");
      labelEl.style.cssText = "min-width:44px;text-align:center;color:#334155;";
      labelEl.textContent = "100%";

      bar.appendChild(mkBtn("−", "Уменьшить", () => zoomBy(-STEP)));
      bar.appendChild(labelEl);
      bar.appendChild(mkBtn("+", "Увеличить (до 300%)", () => zoomBy(STEP)));
      bar.appendChild(mkBtn("Вписать", "Сбросить масштаб и центр", reset));
      bar.appendChild(
        mkBtn("На весь экран", "Открыть схему во весь экран", () => {
          const target = svgEl.parentElement || svgEl;
          if (document.fullscreenElement) {
            document.exitFullscreen && document.exitFullscreen();
          } else if (target.requestFullscreen) {
            target.requestFullscreen();
          }
        })
      );
      toolbarHost.insertBefore(bar, toolbarHost.firstChild);
    }

    if (typeof svgEl.addEventListener === "function") {
      svgEl.addEventListener(
        "wheel",
        (e) => {
          e.preventDefault();
          zoomBy(e.deltaY < 0 ? STEP : -STEP);
        },
        { passive: false }
      );

      svgEl.addEventListener("pointerdown", (e) => {
        if (e.pointerType === "touch") return;
        dragging = true;
        lastX = e.clientX;
        lastY = e.clientY;
        svgEl.style.cursor = "grabbing";
      });

      svgEl.addEventListener("pointermove", (e) => {
        if (!dragging) return;
        const rect = svgEl.getBoundingClientRect();
        const scaleX = rect.width > 0 ? (baseVb.w / zoom) / rect.width : 1;
        const scaleY = rect.height > 0 ? (baseVb.h / zoom) / rect.height : 1;
        panX -= (e.clientX - lastX) * scaleX;
        panY -= (e.clientY - lastY) * scaleY;
        lastX = e.clientX;
        lastY = e.clientY;
        apply();
      });

      const endDrag = () => {
        dragging = false;
        svgEl.style.cursor = "grab";
      };
      svgEl.addEventListener("pointerup", endDrag);
      svgEl.addEventListener("pointerleave", endDrag);

      svgEl.addEventListener(
        "touchstart",
        (e) => {
          if (e.touches.length === 2) {
            const dx = e.touches[0].clientX - e.touches[1].clientX;
            const dy = e.touches[0].clientY - e.touches[1].clientY;
            pinchStartDist = Math.hypot(dx, dy);
            pinchStartZoom = zoom;
          } else if (e.touches.length === 1) {
            dragging = true;
            lastX = e.touches[0].clientX;
            lastY = e.touches[0].clientY;
          }
        },
        { passive: true }
      );

      svgEl.addEventListener(
        "touchmove",
        (e) => {
          if (e.touches.length === 2 && pinchStartDist > 0) {
            e.preventDefault();
            const dx = e.touches[0].clientX - e.touches[1].clientX;
            const dy = e.touches[0].clientY - e.touches[1].clientY;
            const dist = Math.hypot(dx, dy);
            zoom = clampZoom(pinchStartZoom * (dist / pinchStartDist));
            apply();
          } else if (e.touches.length === 1 && dragging) {
            e.preventDefault();
            const rect = svgEl.getBoundingClientRect();
            const scaleX = rect.width > 0 ? (baseVb.w / zoom) / rect.width : 1;
            const scaleY = rect.height > 0 ? (baseVb.h / zoom) / rect.height : 1;
            panX -= (e.touches[0].clientX - lastX) * scaleX;
            panY -= (e.touches[0].clientY - lastY) * scaleY;
            lastX = e.touches[0].clientX;
            lastY = e.touches[0].clientY;
            apply();
          }
        },
        { passive: false }
      );

      svgEl.addEventListener("touchend", () => {
        dragging = false;
        pinchStartDist = 0;
      });
    }

    return { zoomBy, reset, apply, getState: () => ({ zoom, panX, panY }) };
  }

  function autoAttachInDom() {
    if (typeof document === "undefined") return;
    const scan = () => {
      document.querySelectorAll(".route-studio svg, #route-studio-slot svg, svg.studio-svg").forEach((svg) => {
        if (svg.dataset.fdZoomAttached !== "1") {
          attachZoomController(svg, svg.parentElement);
        }
      });
    };
    scan();
    if (typeof MutationObserver !== "undefined") {
      new MutationObserver(scan).observe(document.body || document.documentElement, { childList: true, subtree: true });
    }
  }

  if (typeof document !== "undefined") {
    if (document.readyState === "loading") {
      document.addEventListener("DOMContentLoaded", autoAttachInDom);
    } else {
      autoAttachInDom();
    }
  }

  return {
    MIN_ZOOM,
    MAX_ZOOM,
    STEP,
    clampZoom,
    computeViewBox,
    parseViewBox,
    attachZoomController
  };
});
