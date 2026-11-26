/* FrontierDoc v59.0.2 — компактная карточка первого входа (30 секунд).
 * Показывается один раз, закрывается кнопкой, не блокирует интерфейс. */
(function () {
  "use strict";

  var STORAGE_KEY = "frontierdoc_onboarding_v59_0_2";

  function alreadySeen() {
    try {
      return window.localStorage.getItem(STORAGE_KEY) === "1";
    } catch (error) {
      return false;
    }
  }

  function remember() {
    try {
      window.localStorage.setItem(STORAGE_KEY, "1");
    } catch (error) {
      /* приватный режим — просто закрываем карточку */
    }
  }

  function mount() {
    if (alreadySeen() || document.getElementById("fd-onboarding-card")) return;

    var style = document.createElement("style");
    style.textContent = [
      ".fd-onboarding-card{position:fixed;z-index:9999;right:18px;bottom:18px;max-width:430px;",
      "background:#fff;color:#0f172a;border:1px solid #cbd5e1;border-left:5px solid #1d4ed8;",
      "border-radius:14px;box-shadow:0 18px 45px rgba(15,23,42,.22);padding:14px 16px;",
      "font:14px/1.45 Inter,system-ui,-apple-system,sans-serif}",
      ".fd-onboarding-card *{box-sizing:border-box}",
      ".fd-onboarding-head{display:flex;align-items:flex-start;justify-content:space-between;gap:12px}",
      ".fd-onboarding-title{font-size:1.02rem;font-weight:800;color:#0f172a}",
      ".fd-onboarding-sub{margin:2px 0 8px;color:#475569}",
      ".fd-onboarding-close{border:0;background:#f1f5f9;color:#0f172a;border-radius:8px;",
      "padding:4px 9px;font-size:.82rem;font-weight:700;cursor:pointer}",
      ".fd-onboarding-list{margin:0;padding:0;list-style:none}",
      ".fd-onboarding-list li{margin:0 0 6px;padding-left:16px;position:relative}",
      ".fd-onboarding-list li:before{content:'•';position:absolute;left:2px;color:#1d4ed8;font-weight:900}",
      ".fd-onboarding-ok{margin-top:10px;width:100%;border:0;border-radius:9px;background:#1d4ed8;",
      "color:#fff;padding:9px 12px;font-size:.9rem;font-weight:800;cursor:pointer}",
      "@media(max-width:640px){.fd-onboarding-card{left:10px;right:10px;bottom:10px;max-width:none}}",
      "@media(prefers-reduced-motion:no-preference){.fd-onboarding-card{animation:fd-onboard-in .18s ease-out}",
      "@keyframes fd-onboard-in{from{opacity:0;transform:translateY(8px)}to{opacity:1;transform:none}}"
    ].join("");
    document.head.appendChild(style);

    var card = document.createElement("section");
    card.id = "fd-onboarding-card";
    card.className = "fd-onboarding-card";
    card.setAttribute("aria-label", "Краткое знакомство с FrontierDoc");
    card.innerHTML =
      '<div class="fd-onboarding-head">' +
        '<div class="fd-onboarding-title">FrontierDoc за 30 секунд</div>' +
        '<button type="button" class="fd-onboarding-close" aria-label="Закрыть">Закрыть</button>' +
      '</div>' +
      '<div class="fd-onboarding-sub">Открытая система документооборота и моделирования процессов.</div>' +
      '<ul class="fd-onboarding-list">' +
        '<li>Документы, поручения и согласование — в одном спокойном окне.</li>' +
        '<li>Конструктор маршрутов считает сроки и стоимость, а метод Монте-Карло показывает риск задержки до подписания.</li>' +
        '<li>Цифровые помощники берут рутину на себя, но юридически значимую подпись всегда ставит только человек.</li>' +
        '<li>Для демонстрации используются открытые исторические документы МПС Российской империи 1885–1913 годов.</li>' +
      '</ul>' +
      '<button type="button" class="fd-onboarding-ok">Понятно</button>';

    function close() {
      remember();
      card.remove();
    }

    card.querySelector(".fd-onboarding-close").addEventListener("click", close);
    card.querySelector(".fd-onboarding-ok").addEventListener("click", close);
    document.body.appendChild(card);
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", mount, { once: true });
  } else {
    mount();
  }
})();
