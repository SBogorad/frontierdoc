// Капсулы .fdoc-bundle: экспорт/импорт обезличенного снимка приложения.
// SHA-256 считается по каноническому JSON (рекурсивная сортировка ключей),
// чтобы подпись воспроизводилась на любом устройстве.

const TEST_ATTR = "data-frontier-bundle-input";

function canonical(value) {
  if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
  if (value && typeof value === "object") {
    const keys = Object.keys(value).sort();
    return "{" + keys.map((k) => JSON.stringify(k) + ":" + canonical(value[k])).join(",") + "}";
  }
  return JSON.stringify(value);
}

async function digest(text) {
  const bytes = new TextEncoder().encode(text);
  const hash = await crypto.subtle.digest("SHA-256", bytes);
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
}

function download(text, onDone, hash) {
  try {
    const blob = new Blob([text], { type: "application/json" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    a.href = url;
    a.download = "frontierdoc-bundle.fdoc-bundle";
    document.body.appendChild(a);
    a.click();
    a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 4000);
    onDone("ok:downloaded:" + hash);
  } catch (e) {
    onDone("error:" + (e && e.message ? e.message : String(e)));
  }
}

export function export_bundle(stateJson, onDone) {
  try {
    const payload = {
      bundle_version: "1.0",
      created_at_utc: new Date().toISOString(),
      payload: JSON.parse(stateJson),
    };
    digest(canonical(payload.payload)).then((hash) => {
      const bundle = { ...payload, sha256: hash };
      const text = JSON.stringify(bundle);
      const file = new File([text], "frontierdoc-bundle.fdoc-bundle", { type: "application/json" });
      if (navigator.share && navigator.canShare && navigator.canShare({ files: [file] })) {
        navigator.share({ files: [file], title: "FrontierDoc капсула" })
          .then(() => onDone("ok:shared:" + hash))
          .catch(() => download(text, onDone, hash));
      } else {
        download(text, onDone, hash);
      }
    }).catch((e) => onDone("error:" + (e && e.message ? e.message : String(e))));
  } catch (e) {
    onDone("error:" + (e && e.message ? e.message : String(e)));
  }
}

export function import_bundle(onDone) {
  const input = document.createElement("input");
  input.type = "file";
  input.accept = ".fdoc-bundle,application/json";
  input.setAttribute(TEST_ATTR, "1");
  input.style.display = "none";
  document.body.appendChild(input);

  const cleanup = () => { try { input.remove(); } catch (_) { /* noop */ } };

  input.addEventListener("cancel", () => { cleanup(); onDone("cancelled"); });
  input.addEventListener("change", async () => {
    const file = input.files && input.files[0];
    if (!file) { cleanup(); onDone("cancelled"); return; }
    try {
      const bundle = JSON.parse(await file.text());
      if (!bundle || bundle.bundle_version !== "1.0" || !bundle.sha256 || !bundle.payload) {
        cleanup(); onDone("BAD_BUNDLE_FORMAT"); return;
      }
      const hash = await digest(canonical(bundle.payload));
      if (hash !== bundle.sha256) {
        cleanup(); onDone("BAD_BUNDLE_HASH"); return;
      }
      cleanup();
      onDone("ok:" + JSON.stringify(bundle.payload));
    } catch (e) {
      cleanup();
      onDone("BAD_BUNDLE_FORMAT:" + (e && e.message ? e.message : String(e)));
    }
  });
  input.click();
}
