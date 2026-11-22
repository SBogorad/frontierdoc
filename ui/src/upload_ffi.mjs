// Загрузка файла из браузера на POST /api/documents/:id/attachments.
// Клиентское имя файла НЕ используется в пути на сервере (там <uuid>.bin).

export function pick_and_upload(docId, onDone) {
  const input = document.createElement("input");
  input.type = "file";
  input.style.display = "none";

  input.addEventListener("cancel", () => {
    // Пользователь закрыл диалог — скрытый input остался бы в DOM (утечка).
    input.remove();
    onDone("cancelled");
  });

  input.addEventListener("change", () => {
    const file = input.files && input.files[0];
    if (!file) {
      input.remove();
      return onDone("cancelled");
    }

    const form = new FormData();
    form.append("file", file);

    fetch("/api/documents/" + encodeURIComponent(docId) + "/attachments", {
      method: "POST",
      body: form,
    })
      .then(async (res) => {
        if (!res.ok) {
          const text = await res.text();
          onDone("error:" + res.status + ":" + text.slice(0, 120));
          return;
        }
        const data = await res.json();
        onDone("ok:" + (data.att_id || "") + ":" + (data.sha256 || ""));
      })
      .catch((err) => onDone("error:network:" + String(err).slice(0, 80)))
      .finally(() => input.remove());
  });

  document.body.appendChild(input);
  input.click();
}
