/* FrontierDoc v66.3.3 — Компактная карточка первого входа (30-секундный онбординг, STATIC_ONLY).
 * Выполняет требования актов «Эгиды» №197, №204 и Раздела 4 №251 (Reliability / C.A.R.E.):
 * - Объясняет назначение системы, конструктор маршрутов + Монте-Карло + D.A.R.E., роль цифровых помощников
 *   (юридически значимая подпись строго за человеком с МЧД-003) и смысл исторического тест-полигона МПС (1885–1913).
 * - Включает строку честных ограничений (Раздел 4 №251).
 * - Не перекрывает интерфейс модалкой, закрывается кнопкой «Понятно, скрыть» с сохранением в localStorage.
 * Clean-Room, MIT, 0 внешних зависимостей.
 */
(function () {
  "use strict";

  if (typeof window === "undefined" || typeof document === "undefined") {
    return;
  }
  if (window.FrontierOnboarding && window.FrontierOnboarding.version === "66.3.3") {
    return;
  }

  var STORAGE_KEY = "frontierdoc_onboarding_v66_3_3_dismissed";
  var HONEST_LIMITS_TEXT =
    "Чего система НЕ делает: не подписывает юридические документы вместо человека и не требует переноса закрытых данных в чужое облако.";

  function isDismissed() {
    try {
      return window.localStorage && window.localStorage.getItem(STORAGE_KEY) === "1";
    } catch (_) {
      return false;
    }
  }

  function setDismissed(flag) {
    try {
      if (window.localStorage) {
        if (flag) window.localStorage.setItem(STORAGE_KEY, "1");
        else window.localStorage.removeItem(STORAGE_KEY);
      }
    } catch (_) {
      // ignore storage errors in restricted contexts
    }
  }

  function injectStyles() {
    if (document.getElementById("fd-onboard-styles")) return;
    var css = [
      /* v66.3.3 (акт №367, раздел 3): карточка первого входа — оверлей, а не блок в потоке.
         Раньше она вставлялась перед #app и сдвигала всё приложение ниже первого экрана.
         position:fixed не сдвигает контент; release_version_visible сохранён (подпись · vX.Y.Z на карточке). */
      "#fd-onboard-card{position:fixed;top:64px;left:50%;transform:translateX(-50%);z-index:9000;margin:0;width:min(1040px,calc(100vw - 24px));max-height:calc(100dvh - 76px);overflow:auto;padding:14px 18px;border-radius:12px;border:1px solid #bfdbfe;background:#f8fafc;color:#0f172a;font:400 13.5px/1.45 system-ui,-apple-system,sans-serif;box-shadow:0 6px 18px rgba(15,23,42,.08);overscroll-behavior:contain;}",
      "#fd-onboard-card.hidden{display:none;}",
      ".fd-ob-head{display:flex;justify-content:space-between;align-items:center;gap:12px;margin-bottom:10px;flex-wrap:wrap;}",
      ".fd-ob-title{font-size:15px;font-weight:700;color:#0f172a;margin:0;}",
      ".fd-ob-sub{font-size:12px;color:#475569;margin-left:8px;font-weight:500;}",
      ".fd-ob-grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(215px,1fr));gap:10px;margin-bottom:10px;}",
      ".fd-ob-item{background:#ffffff;border:1px solid #e2e8f0;border-radius:9px;padding:10px 12px;}",
      ".fd-ob-item strong{display:block;font-size:13px;color:#1e3a8a;margin-bottom:4px;}",
      ".fd-ob-item p{margin:0;font-size:12.5px;color:#334155;}",
      ".fd-ob-limits{margin:0 0 10px 0;padding:8px 12px;border-radius:8px;border:1px solid #cbd5e1;background:#ffffff;font-size:12.5px;color:#1e293b;}",
      ".fd-ob-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center;justify-content:space-between;}",
      ".fd-ob-links{display:flex;flex-wrap:wrap;gap:8px;}",
      ".fd-ob-btn{padding:6px 12px;border-radius:8px;border:1px solid #cbd5e1;background:#ffffff;color:#0f172a;font:600 12px/1.2 inherit;cursor:pointer;}",
      ".fd-ob-btn:hover{background:#eff6ff;border-color:#93c5fd;}",
      ".fd-ob-btn-primary{background:#1d4ed8;color:#ffffff;border-color:#1d4ed8;}",
      ".fd-ob-btn-primary:hover{background:#1e40af;}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-onboard-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  // v66.3.3: оверлей не должен закрывать шапку, даже когда она переносится на узком экране.
  function positionCard(card) {
    if (!card) return;
    var header = document.querySelector("header.header") || document.querySelector("header");
    var bottom = header ? Math.ceil(header.getBoundingClientRect().bottom) : 64;
    var top = Math.max(bottom + 8, 64);
    card.style.top = top + "px";
    card.style.maxHeight = "calc(100dvh - " + (top + 12) + "px)";
  }

  function render() {
    injectStyles();
    var card = document.getElementById("fd-onboard-card");
    if (!card) {
      card = document.createElement("section");
      card.id = "fd-onboard-card";
      card.setAttribute("aria-label", "Краткое знакомство с FrontierDoc");
      var appRoot = document.getElementById("app");
      if (appRoot && appRoot.parentNode) {
        appRoot.parentNode.insertBefore(card, appRoot);
      } else {
        document.body.insertBefore(card, document.body.firstChild);
      }
    }

    if (isDismissed()) {
      card.className = "hidden";
      return;
    }

    card.className = "";
    card.innerHTML = [
      '<div class="fd-ob-head">',
      '  <div><span class="fd-ob-title">Первый раз здесь? FrontierDoc за 30 секунд</span><span class="fd-ob-sub">Открытая система документооборота и моделирования процессов · v66.3.3</span></div>',
      '  <button type="button" id="fd-ob-hide" class="fd-ob-btn fd-ob-btn-primary">Понятно, скрыть</button>',
      '</div>',
      '<div class="fd-ob-grid">',
      '  <div class="fd-ob-item"><strong>1. Документы и процессы</strong><p>Единое рабочее место для поручений, писем, нормативных документов и маршрутов согласования без лишнего шума.</p></div>',
      '  <div class="fd-ob-item"><strong>2. Конструктор, Монте-Карло и D.A.R.E.</strong><p>Схема маршрута с вероятностным прогнозом сроков и режимом аудита условностей (FACT / CONVENTION / UNKNOWN) помогает найти узкие места заранее.</p></div>',
      '  <div class="fd-ob-item"><strong>3. Помощники и подпись человека</strong><p>Цифровые помощники готовят черновики и технические сводки, но юридически значимую подпись (МЧД-003) всегда ставит только человек.</p></div>',
      '  <div class="fd-ob-item"><strong>4. Исторический тест-полигон МПС</strong><p>Для открытой демонстрации используются рассекреченные документы МПС Российской империи (1881–1913 гг.) — без реальных корпоративных данных.</p></div>',
      '</div>',
      '<p id="fd-ob-honest-limits" class="fd-ob-limits" data-honest-limits="1"><strong>Чего система НЕ делает:</strong> не подписывает юридические документы вместо человека и не требует переноса закрытых данных в чужое облако.</p>',
      '<div class="fd-ob-actions">',
      '  <div class="fd-ob-links">',
      '    <button type="button" class="fd-ob-btn" data-ob-act="day">Мои 3 задачи без рутины</button>',
      '    <button type="button" class="fd-ob-btn" data-ob-act="meeting">Цикл совещания</button>',
      '    <button type="button" class="fd-ob-btn" data-ob-act="mps">Исторический тест-полигон МПС</button>',
      '  </div>',
      '  <span style="font-size:11.5px;color:#64748b;">Статический режим (STATIC_ONLY) · Карточку можно вернуть в любой момент.</span>',
      '</div>'
    ].join("");

    // Lustre монтирует шапку асинхронно, поэтому меряем несколько раз.
    positionCard(card);
    [0, 120, 400, 900].forEach(function (delay) {
      setTimeout(function () { positionCard(card); }, delay);
    });
    if (!window.__fdObResize) {
      window.__fdObResize = true;
      window.addEventListener("resize", function () {
        positionCard(document.getElementById("fd-onboard-card"));
      });
    }

    var hideBtn = document.getElementById("fd-ob-hide");
    if (hideBtn) {
      hideBtn.addEventListener("click", function () {
        setDismissed(true);
        card.className = "hidden";
      });
    }

    var acts = card.querySelectorAll("[data-ob-act]");
    for (var i = 0; i < acts.length; i++) {
      acts[i].addEventListener("click", function (ev) {
        var act = ev.currentTarget.getAttribute("data-ob-act");
        if (act === "day" && window.FrontierDayWithoutRoutine) window.FrontierDayWithoutRoutine.open();
        if (act === "meeting" && window.FrontierMeetingCycle) window.FrontierMeetingCycle.open();
        if (act === "mps" && window.FrontierMpsPlayer) window.FrontierMpsPlayer.open();
      });
    }
  }

  window.FrontierOnboarding = {
    version: "66.3.3",
    storageKey: STORAGE_KEY,
    honestLimitsText: HONEST_LIMITS_TEXT,
    show: function () { setDismissed(false); render(); },
    hide: function () { setDismissed(true); render(); },
    isDismissed: isDismissed
  };

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", render);
  } else {
    render();
  }
})();
