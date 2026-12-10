#!/usr/bin/env python3
"""Autonomous E2E verifier for the active FrontierDoc /app UI.

After the v0.1.0 Archimedes cleanup the legacy single-file `priv/ui/index.html`
is gone: the active UI is `priv/ui/app.html` plus three external deferred scripts
(`app_core.js`, `s01_document_card_preview.js`, `s16_process_graph_panel.js`).
This gate keeps the original E2E assertions (DOM contract, user-visible text,
Calm UI 4+1 metrics, real V8 execution with 0 console errors) but runs them
against the active UI. `priv/ui/index.html` is intentionally NOT restored.
"""
import json
import re
import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from ui_asset_resolver import ui_asset as ui_asset_path

ROOT = Path(__file__).resolve().parent.parent
APP_HTML = ui_asset_path(ROOT, "priv/ui/app.html")

HARNESS_TEMPLATE = r"""
const knownIds = __IDS__;
const scriptSources = __SCRIPTS__;
const consoleErrors = [];
const elements = new Map();

function makeClassList(el) {
  const set = new Set(String(el.className || "").split(/\s+/).filter(Boolean));
  return {
    add: (...cs) => cs.forEach((c) => set.add(c)),
    remove: (...cs) => cs.forEach((c) => set.delete(c)),
    toggle: (c, force) => {
      if (typeof force === "boolean") { if (force) set.add(c); else set.delete(c); return force; }
      if (set.has(c)) { set.delete(c); return false; }
      set.add(c); return true;
    },
    contains: (c) => set.has(c),
    values: () => Array.from(set),
  };
}
function makeElement(id) {
  const attrs = {};
  if (id) attrs.id = id;
  const el = {
    id: id || "",
    tagName: "DIV",
    className: "",
    innerHTML: "",
    textContent: "",
    value: "",
    checked: false,
    disabled: false,
    style: { display: "block" },
    dataset: {},
    children: [],
    attrs,
    listeners: {},
    parentElement: null,
    firstChild: null,
    appendChild(ch) { this.children.push(ch); ch.parentNode = this; this.firstChild = this.children[0]; return ch; },
    removeChild(ch) { this.children = this.children.filter((x) => x !== ch); return ch; },
    insertBefore(ch) { return this.appendChild(ch); },
    addEventListener(t, fn) { (this.listeners[t] ||= []).push(fn); },
    removeEventListener() {},
    dispatch(t, ev) { (this.listeners[t] || []).forEach((fn) => fn(ev || { preventDefault() {}, stopPropagation() {} })); },
    click() { this.dispatch("click", { preventDefault() {}, stopPropagation() {} }); },
    setAttribute(k, v) { this.attrs[k] = String(v); },
    getAttribute(k) { return Object.prototype.hasOwnProperty.call(this.attrs, k) ? this.attrs[k] : null; },
    removeAttribute(k) { delete this.attrs[k]; },
    querySelectorAll() { return []; },
    querySelector() { return makeElement("query"); },
    focus() {},
    scrollIntoView() {},
    getBoundingClientRect() { return { width: 900, height: 600, top: 0, left: 0 }; },
  };
  el.classList = makeClassList(el);
  return el;
}
knownIds.forEach((id) => elements.set(id, makeElement(id)));
const bodyEl = makeElement("body");
bodyEl.className = "";
bodyEl.classList = makeClassList(bodyEl);
const documentObj = {
  readyState: "loading",
  body: bodyEl,
  documentElement: makeElement("html"),
  activeElement: bodyEl,
  getElementById(id) { if (!elements.has(id)) elements.set(id, makeElement(id)); return elements.get(id); },
  createElement(tag) { const el = makeElement(""); el.tagName = String(tag).toUpperCase(); return el; },
  querySelectorAll() { return []; },
  querySelector() { return makeElement("query"); },
  addEventListener(ev, fn) { (documentObj._listeners ||= {})[ev] ||= []; documentObj._listeners[ev].push(fn); },
};
function fireDocument(ev) { ((documentObj._listeners || {})[ev] || []).forEach((fn) => { try { fn(); } catch (e) { consoleErrors.push(String(e)); } }); }
global.window = global;
global.document = documentObj;
global.location = { protocol: "file:", href: "file:///priv/ui/app.html", reload() {} };
Object.defineProperty(global, "navigator", { value: { clipboard: { writeText: async () => {} }, serviceWorker: null }, configurable: true, writable: true });
global.localStorage = {
  _d: {},
  getItem(k) { return Object.prototype.hasOwnProperty.call(this._d, k) ? this._d[k] : null; },
  setItem(k, v) { this._d[k] = String(v); },
  removeItem(k) { delete this._d[k]; },
};
global.fetch = async () => ({ ok: false, status: 401, json: async () => ({}) });
global.Blob = class Blob { constructor(parts) { this.parts = parts; } };
global.URL = { createObjectURL: () => "blob:mock" };
global.EventSource = class EventSource { constructor() {} close() {} };
global.CustomEvent = class CustomEvent { constructor(t, o) { this.type = t; Object.assign(this, o || {}); } };
global.confirm = () => true;
global.alert = () => {};
global.setTimeout = (fn) => { try { fn(); } catch (e) { consoleErrors.push(String(e)); } return 1; };
global.setInterval = () => 1;
global.clearInterval = () => {};
global.clearTimeout = () => {};
global.addEventListener = () => {};
const origError = console.error;
console.error = (...args) => { consoleErrors.push(args.join(" ")); origError(...args); };

for (const src of scriptSources) {
  try { eval(src); } catch (e) { consoleErrors.push("SCRIPT_LOAD: " + (e && e.stack ? e.stack : String(e))); }
}
fireDocument("DOMContentLoaded");

const core = global.FrontierAppCore;
if (!core || typeof core.initApp !== "function") throw new Error("FrontierAppCore.initApp missing");
if (typeof core.formatApiErrorReason !== "function") throw new Error("formatApiErrorReason missing");
const app = core.initApp();
if (!app || typeof app.switchTab !== "function") throw new Error("switchTab missing after initApp");

// Active UI has three explicit views; switch through all of them (legacy E2E did 8 contours).
function assertTab(tabId, viewId, otherViews) {
  app.switchTab(tabId);
  const tab = document.getElementById("fd-tab-" + (tabId === "messages" ? "messages" : tabId));
  if (!tab || tab.getAttribute("aria-selected") !== "true") throw new Error("Tab " + tabId + " not selected");
  const view = document.getElementById(viewId);
  if (!view || view.classList.contains("fd-hidden")) throw new Error("View " + viewId + " not visible");
  for (const oid of otherViews) {
    const other = document.getElementById(oid);
    if (other && !other.classList.contains("fd-hidden")) throw new Error("View " + oid + " must be hidden");
  }
}
assertTab("s01", "fd-view-s01", ["fd-view-messages", "fd-view-s16"]);
assertTab("s16", "fd-view-s16", ["fd-view-messages", "fd-view-s01"]);
assertTab("messages", "fd-view-messages", ["fd-view-s01", "fd-view-s16"]);

// 152-FZ / Human Gate: error reason must stay human-readable and tokenized.
const reason = core.formatApiErrorReason(403, { error: "participant_unmapped" });
if (!reason.includes("participant_unmapped")) throw new Error("403 reason must expose the machine-readable code");

// Optional 1885 showcase link must stay hidden when the route is absent.
const slot = document.getElementById("fd-optional-showcase-slot");
const probe = await core.probeOptionalShowcase(slot);
if (probe.visible !== false || !slot.classList.contains("fd-hidden")) throw new Error("Optional showcase must be hidden on 404");

console.log(JSON.stringify({
  ok: consoleErrors.length === 0,
  ids_count: knownIds.length,
  scripts_count: scriptSources.length,
  errors: consoleErrors,
  tabs_checked: 3,
}));
"""


def run_v8_dom_e2e_harness(html_text: str, script_sources: list[str]) -> dict:
    all_ids = sorted(set(re.findall(r'id="([^"]+)"', html_text)))
    harness_js = (
        HARNESS_TEMPLATE.replace("__IDS__", json.dumps(all_ids))
        .replace("__SCRIPTS__", json.dumps(script_sources))
    )
    with tempfile.NamedTemporaryFile("w", suffix=".mjs", delete=False, encoding="utf-8") as tf:
        tf.write(harness_js)
        temp_js_path = tf.name
    try:
        res = subprocess.run(["node", temp_js_path], capture_output=True, text=True, timeout=30)
    finally:
        Path(temp_js_path).unlink(missing_ok=True)
    if res.returncode != 0:
        raise RuntimeError(f"Node V8 E2E execution failed:\n{res.stderr}\n{res.stdout}")
    lines = [ln for ln in res.stdout.strip().splitlines() if ln.startswith("{")]
    if not lines:
        raise RuntimeError(f"Node V8 E2E produced no report:\n{res.stdout}\n{res.stderr}")
    return json.loads(lines[-1])


def load_active_ui() -> tuple[str, list[str]]:
    html_text = APP_HTML.read_text(encoding="utf-8")
    sources: list[str] = []
    for src in re.findall(r'<script\b[^>]*\bsrc="/app/static/([^"]+\.js)"', html_text, re.I):
        path = ui_asset_path(ROOT, "priv/ui/" + src)
        if not path.is_file():
            raise FileNotFoundError(f"Активный UI скрипт отсутствует: {path}")
        sources.append(path.read_text(encoding="utf-8"))
    if not sources:
        raise AssertionError("В priv/ui/app.html не найдены внешние UI-скрипты")
    return html_text, sources


def verify_app_visible_text(html_text: str) -> None:
    stale_terms = [
        "турникет", "Цезарь", "Агриппа", "Брут", "Поллион", "Долабелла",
        "сестерции", "Self-Test", "Offline (локальный кэш)",
    ]
    lowered = html_text.lower()
    found = [t for t in stale_terms if t.lower() in lowered]
    if found:
        raise AssertionError("устаревшие формулировки активного UI: " + ", ".join(found))
    required_terms = [
        "Входящие и отправка", "Карточка документа S-01", "Граф процессов S-16",
        "МЧД 003", "ПДн токенизированы", "Human Gate", "Токен доступа",
    ]
    missing = [t for t in required_terms if t not in html_text]
    if missing:
        raise AssertionError("отсутствуют обязательные формулировки активного UI: " + ", ".join(missing))


def verify_calm_ui_first_screen_metrics(html_text: str) -> dict:
    """Calm UI 4±1 для активного UI: <=3 primary, 3 вкладки, 0 неразмеченных кнопок."""
    buttons = re.findall(r"<button\b[^>]*>", html_text)
    primary = [b for b in buttons if 'data-primary-action="1"' in b]
    tabs = [b for b in buttons if 'role="tab"' in b]
    quiet = [b for b in buttons if "fd-btn-quiet" in b]
    other = [b for b in buttons if b not in primary and b not in tabs and b not in quiet]
    gradients = len(re.findall(r"linear-gradient|radial-gradient", html_text))
    m = re.search(r"grid-template-columns\s*:\s*minmax\(0,\s*([\d.]+)fr\)\s+minmax\(0,\s*([\d.]+)fr\)", html_text)
    doc_ratio = round(float(m.group(2)) / (float(m.group(1)) + float(m.group(2))), 4) if m else 0.0
    return {
        "first_screen_buttons": len(buttons),
        "preset_buttons": len(primary),
        "section_buttons": len(tabs),
        "quiet_buttons": len(quiet),
        "other_buttons": len(other),
        "decorative_gradient_blocks": gradients,
        "document_area_ratio": doc_ratio,
    }


def check_calm_ui_button_invariants(metrics: dict) -> list[str]:
    violations = []
    if metrics["preset_buttons"] > 3:
        violations.append(f"PRESET_BUTTONS: {metrics['preset_buttons']} > 3")
    if metrics["section_buttons"] > 5:
        violations.append(f"SECTION_BUTTONS: {metrics['section_buttons']} > 5")
    if metrics["other_buttons"] != 0:
        violations.append(f"OTHER_BUTTONS: {metrics['other_buttons']} != 0")
    if metrics["decorative_gradient_blocks"] != 0:
        violations.append(f"DECORATIVE_GRADIENTS: {metrics['decorative_gradient_blocks']} != 0")
    if metrics["document_area_ratio"] < 0.6:
        violations.append(f"DOCUMENT_AREA_RATIO: {metrics['document_area_ratio']} < 0.6")
    return violations


def self_test_calm_ui_button_invariants() -> int:
    def fixture(preset: int, tabs: int, extra: int) -> str:
        parts = ['<body><div id="fd-app-root">', '<div style="grid-template-columns:minmax(0,1fr) minmax(0,2.2fr)">']
        parts += [f'<button class="fd-btn fd-btn-primary" data-primary-action="1">P{i}</button>' for i in range(preset)]
        parts += [f'<button class="fd-tab" role="tab">T{i}</button>' for i in range(tabs)]
        parts += [f'<button class="unknown-btn">X{i}</button>' for i in range(extra)]
        parts += ["</div></div>"]
        return "".join(parts)

    cases = [
        ("baseline", fixture(3, 3, 0), []),
        ("extra_unmarked_button", fixture(3, 3, 1), ["OTHER_BUTTONS"]),
        ("fourth_primary_button", fixture(4, 3, 0), ["PRESET_BUTTONS"]),
        ("sixth_tab_button", fixture(3, 6, 0), ["SECTION_BUTTONS"]),
    ]
    passed = 0
    for name, html, expected in cases:
        violations = check_calm_ui_button_invariants(verify_calm_ui_first_screen_metrics(html))
        codes = [v.split(":", 1)[0] for v in violations]
        if (not expected and not violations) or (expected and codes == expected):
            passed += 1
        else:
            print(f"❌ [CALM_UI_SELF_TEST_FAIL] {name}: violations={violations}, expected={expected}")
            return 1
    print(f"✅ CALM_UI_BUTTON_INVARIANTS_SELF_TEST_PASS cases={passed}/{len(cases)} mutations_caught=3/3")
    return 0


def main() -> int:
    try:
        html_text, sources = load_active_ui()
    except (OSError, AssertionError) as exc:
        print(f"❌ [E2E-MISSING] Активный UI priv/ui/app.html недоступен: {exc}")
        return 1
    try:
        verify_app_visible_text(html_text)
    except AssertionError as exc:
        print(f"❌ [APP-UI-TEXT] {exc}")
        return 1
    required_dom_ids = [
        "fd-app-root", "fd-auth-panel", "fd-token-input", "fd-token-save-btn",
        "fd-human-gate", "fd-hg-register-btn", "fd-tab-messages", "fd-tab-s01",
        "fd-tab-s16", "fd-view-messages", "fd-view-s01", "fd-view-s16",
        "fd-s01-host", "fd-s16-host", "fd-app-footer", "fd-optional-showcase-slot",
    ]
    for rid in required_dom_ids:
        if f'id="{rid}"' not in html_text:
            print(f"❌ [E2E-DOM-ID-MISSING] В priv/ui/app.html отсутствует обязательный элемент id='{rid}'")
            return 1

    metrics = verify_calm_ui_first_screen_metrics(html_text)
    violations = check_calm_ui_button_invariants(metrics)
    if violations:
        print(f"❌ [CALM-UI-INVARIANT-BREACH] {metrics}; кнопки: {violations}")
        return 1

    try:
        report = run_v8_dom_e2e_harness(html_text, sources)
    except (RuntimeError, ValueError) as exc:
        print(f"❌ [E2E-JS-RUNTIME-ERROR] {exc}")
        return 1
    if not report.get("ok"):
        print("❌ [E2E-JS-RUNTIME-ERROR] Ошибки при прокликивании активного UI в V8:")
        for err in report.get("errors", []):
            print("  -", err)
        return 1
    print(
        f"✅ E2E UI & V8 HEADLESS VERIFIER OK: app.html, {report['scripts_count']} JS-скриптов, "
        f"{report['ids_count']} DOM-узлов, 3 вкладки (Входящие/S-01/S-16), Human Gate, "
        "0 ошибок JS в консоли."
    )
    return 0


if __name__ == "__main__":
    if "--self-test" in sys.argv[1:]:
        sys.exit(self_test_calm_ui_button_invariants())
    sys.exit(main())
