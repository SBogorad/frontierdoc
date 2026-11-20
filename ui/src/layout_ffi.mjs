// Перетаскиваемые разделители панелей.
// Ширины живут в CSS-переменных --left-w / --right-w и запоминаются в localStorage.

const LIMITS = { left: [180, 360], right: [280, 520] };
const DEFAULTS = { left: 220, right: 360 };

function applyWidths() {
  const root = document.documentElement;
  for (const side of ["left", "right"]) {
    const saved = Number(localStorage.getItem("frontier-" + side + "-w"));
    const value = Number.isFinite(saved) && saved > 0 ? saved : DEFAULTS[side];
    root.style.setProperty("--" + side + "-w", clamp(side, value) + "px");
  }
}

function clamp(side, value) {
  const [min, max] = LIMITS[side];
  return Math.max(min, Math.min(max, value));
}

export function initSplitters() {
  applyWidths();

  const root = document.documentElement;

  document.querySelectorAll(".splitter").forEach((el) => {
    const side = el.dataset.split;
    if (!side || el.dataset.bound === "1") return;
    el.dataset.bound = "1";

    let startX = 0;
    let startW = 0;

    const onMove = (ev) => {
      const x = ev.touches ? ev.touches[0].clientX : ev.clientX;
      const delta = side === "left" ? x - startX : startX - x;
      root.style.setProperty("--" + side + "-w", clamp(side, startW + delta) + "px");
    };

    const onUp = () => {
      el.classList.remove("dragging");
      const current = parseInt(
        getComputedStyle(root).getPropertyValue("--" + side + "-w"),
        10
      );
      if (Number.isFinite(current)) localStorage.setItem("frontier-" + side + "-w", String(current));
      window.removeEventListener("mousemove", onMove);
      window.removeEventListener("mouseup", onUp);
      window.removeEventListener("touchmove", onMove);
      window.removeEventListener("touchend", onUp);
      window.dispatchEvent(new Event("resize"));
    };

    const onDown = (ev) => {
      ev.preventDefault();
      startX = ev.touches ? ev.touches[0].clientX : ev.clientX;
      startW = parseInt(
        getComputedStyle(root).getPropertyValue("--" + side + "-w"),
        10
      ) || DEFAULTS[side];
      el.classList.add("dragging");
      window.addEventListener("mousemove", onMove);
      window.addEventListener("mouseup", onUp);
      window.addEventListener("touchmove", onMove, { passive: false });
      window.addEventListener("touchend", onUp);
    };

    // Двойной клик — сброс к ширине по умолчанию.
    const onDouble = () => {
      localStorage.removeItem("frontier-" + side + "-w");
      root.style.setProperty("--" + side + "-w", DEFAULTS[side] + "px");
      window.dispatchEvent(new Event("resize"));
    };

    el.addEventListener("mousedown", onDown);
    el.addEventListener("touchstart", onDown, { passive: false });
    el.addEventListener("dblclick", onDouble);
  });
}
