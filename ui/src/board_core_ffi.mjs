// v54 board-core: локальный Rust/WASM-движок маршрутов без внешних запросов.
// Все обращения идут только к статическим ресурсам /app/static/board-core/.

const BASE = "/app/static/board-core/";
let modulePromise;

async function load() {
  if (!modulePromise) {
    modulePromise = import(BASE + "board_core.js").then(async (mod) => {
      await mod.default(BASE + "board_core_bg.wasm");
      return mod;
    }).catch((err) => {
      modulePromise = undefined;
      throw err;
    });
  }
  return modulePromise;
}

function message(err) {
  return err && err.message ? err.message : String(err);
}

async function invoke(name, args) {
  try {
    const mod = await load();
    return "ok:" + mod[name](...args);
  } catch (err) {
    return "error:" + message(err);
  }
}

export function init_board_core(onDone) {
  load().then(() => onDone("ok:ready")).catch((err) => onDone("error:" + message(err)));
}

export function validate_bpmn(modelJson, onDone) {
  invoke("validate_bpmn", [modelJson]).then(onDone);
}

export function run_bpmn(modelJson, onDone) {
  invoke("run_bpmn", [modelJson]).then(onDone);
}

export function simulate_bpmn_seed_string(modelJson, seed, runs, onDone) {
  invoke("simulate_bpmn_seed_string", [modelJson, seed, runs]).then(onDone);
}

export function export_bpmn_xml(modelJson, fileName, onDone) {
  invoke("export_bpmn_xml", [modelJson]).then((result) => {
    if (!result.startsWith("ok:")) { onDone(result); return; }
    try {
      const xml = result.slice(3);
      const blob = new Blob([xml], { type: "application/xml" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = fileName || "frontierdoc-route.bpmn";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 4000);
      onDone("ok:downloaded");
    } catch (err) {
      onDone("error:" + message(err));
    }
  });
}

export function import_bpmn_xml(onDone) {
  const input = document.createElement("input");
  input.type = "file";
  input.accept = ".bpmn,application/xml,text/xml";
  input.style.display = "none";
  document.body.appendChild(input);
  const cleanup = () => { try { input.remove(); } catch (_) { /* noop */ } };
  input.addEventListener("cancel", () => { cleanup(); onDone("cancelled"); });
  input.addEventListener("change", async () => {
    const file = input.files && input.files[0];
    if (!file) { cleanup(); onDone("cancelled"); return; }
    try {
      const xml = await file.text();
      const result = await invoke("import_bpmn_xml", [xml]);
      cleanup();
      onDone(result);
    } catch (err) {
      cleanup();
      onDone("error:" + message(err));
    }
  });
  input.click();
}
