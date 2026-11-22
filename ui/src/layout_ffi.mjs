// Перетаскиваемые разделители панелей.
//
// ВАЖНО: Lustre выполняет synchronous-эффекты (effect.from) ДО первого рендера,
// поэтому в момент init_splitters() элементов .splitter в DOM ещё нет.
// Привязка на сами элементы не сработает никогда — используем делегирование
// событий на document и ленивый поиск ближайшего .splitter.

const LIMITS = { left: [180, 360], right: [280, 520] };
const DEFAULTS = { left: 220, right: 360 };

let installed = false;

function root() {
  return document.documentElement;
}

function clamp(side, value) {
  const [min, max] = LIMITS[side];
  return Math.max(min, Math.min(max, value));
}

function currentWidth(side) {
  const raw = getComputedStyle(root()).getPropertyValue("--" + side + "-w");
  const parsed = parseInt(raw, 10);
  return Number.isFinite(parsed) ? parsed : DEFAULTS[side];
}

function setWidth(side, value) {
  root().style.setProperty("--" + side + "-w", clamp(side, value) + "px");
}

export function applySavedWidths() {
  for (const side of ["left", "right"]) {
    const saved = Number(localStorage.getItem("frontier-" + side + "-w"));
    if (Number.isFinite(saved) && saved > 0) setWidth(side, saved);
  }
}

export function initSplitters() {
  applySavedWidths();
  if (installed) return;
  installed = true;

  let active = null; // { side, startX, startW }
  let activeEl = null;

  const stop = () => {
    if (!active) return;
    const { side } = active;
    if (activeEl) activeEl.classList.remove("dragging");
    activeEl = null;
    const value = currentWidth(side);
    if (Number.isFinite(value)) {
      localStorage.setItem("frontier-" + side + "-w", String(value));
    }
    document.body.style.cursor = "";
    active = null;
    document.removeEventListener("mousemove", onMove);
    document.removeEventListener("mouseup", stop);
    document.removeEventListener("touchmove", onMove);
    document.removeEventListener("touchend", stop);
    document.removeEventListener("touchcancel", stop);
    window.removeEventListener("blur", stop);
    window.dispatchEvent(new Event("resize"));
  };

  const onMove = (ev) => {
    if (!active) return;
    ev.preventDefault();
    const x = ev.touches ? ev.touches[0].clientX : ev.clientX;
    const delta = active.side === "left" ? x - active.startX : active.startX - x;
    setWidth(active.side, active.startW + delta);
  };

  // Делегирование: ловим нажатие в любом месте документа.
  document.addEventListener("mousedown", (ev) => {
    const el = ev.target && ev.target.closest ? ev.target.closest(".splitter") : null;
    if (!el) return;
    const side = el.dataset.split;
    if (!side || !LIMITS[side]) return;

    ev.preventDefault();
    active = { side, startX: ev.clientX, startW: currentWidth(side) };
    activeEl = el;
    el.classList.add("dragging");
    document.body.style.cursor = "col-resize";
    document.addEventListener("mousemove", onMove);
    document.addEventListener("mouseup", stop);
    window.addEventListener("blur", stop);
  });

  document.addEventListener("touchstart", (ev) => {
    const el = ev.target && ev.target.closest ? ev.target.closest(".splitter") : null;
    if (!el) return;
    const side = el.dataset.split;
    if (!side || !LIMITS[side]) return;
    if (!ev.touches[0]) return;

    active = { side, startX: ev.touches[0].clientX, startW: currentWidth(side) };
    activeEl = el;
    el.classList.add("dragging");
    document.addEventListener("touchmove", onMove, { passive: false });
    document.addEventListener("touchend", stop);
    document.addEventListener("touchcancel", stop);
    window.addEventListener("blur", stop);
  }, { passive: true });

  // Двойной клик — сброс ширины к значению по умолчанию.
  document.addEventListener("dblclick", (ev) => {
    const el = ev.target && ev.target.closest ? ev.target.closest(".splitter") : null;
    if (!el) return;
    const side = el.dataset.split;
    if (!side || !LIMITS[side]) return;
    localStorage.removeItem("frontier-" + side + "-w");
    setWidth(side, DEFAULTS[side]);
    window.dispatchEvent(new Event("resize"));
  });
}
