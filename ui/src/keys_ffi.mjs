// Глобальные горячие клавиши. Обычные клавиши игнорируются, когда фокус
// в поле ввода (кроме Escape и Ctrl/Cmd+K).

let installed = false;

function inEditable(el) {
  if (!el) return false;
  const tag = (el.tagName || "").toLowerCase();
  return tag === "input" || tag === "textarea" || tag === "select" || el.isContentEditable;
}

// Enter на кнопке, ссылке или <summary> браузер превращает в click на keydown.
// preventDefault() отменяет этот click, поэтому такие элементы пропускаем:
// активация с клавиатуры важнее хоткея «открыть документ».
function onActivatable(el) {
  if (!el) return false;
  const tag = (el.tagName || "").toLowerCase();
  if (tag === "button" || tag === "a" || tag === "summary") return true;
  return el.role === "button" || el.role === "link" || el.role === "treeitem";
}

export function install(onKey) {
  if (installed) return;
  installed = true;

  document.addEventListener("keydown", (ev) => {
    const modK = (ev.ctrlKey || ev.metaKey) && (ev.key === "k" || ev.key === "K");
    if (ev.key === "Escape" || modK) {
      ev.preventDefault();
      onKey(ev.key === "Escape" ? "Escape" : "CtrlK");
      return;
    }

    if (inEditable(ev.target)) return;
    if (ev.ctrlKey || ev.metaKey || ev.altKey) return;
    if (ev.key === "Enter" && onActivatable(ev.target)) return;

    const key = ev.key;
    const known = [
      "j", "J", "k", "K", "ArrowDown", "ArrowUp", "Enter",
      "1", "2", "3", "n", "N", "a", "A", "?", "/",
    ];
    if (!known.includes(key)) return;

    ev.preventDefault();
    onKey(key);
  });
}
