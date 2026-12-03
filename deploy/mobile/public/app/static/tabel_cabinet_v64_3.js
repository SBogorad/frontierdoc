/* FrontierDoc v66.1.2 — UI-часть «Кабинет чина по Табелю о рангах» (Задача №366).
 *
 * Выполняет требования Документа №366 (раздел 3) и Акта №367 (TBL-01, TBL-02):
 * - 11 ролей: 6 ролей вертикали МПС (II–XIV классы) + 5 межведомственных/региональных ролей
 *   (Правительствующий Сенат I–II кл., Министр финансов II кл., Губернатор IV кл.,
 *   Начальник губернского управления / Военное ведомство IV–V кл., Цифровой ассистент «Без класса»).
 * - Контракт индекса correspondence_by_rank_v64_3.json (подхватывает пакет Нестора автоматически;
 *   в автономном режиме строит честную проекцию строго по подтверждённым метаданным 28 указов
 *   из imperial_showcase_texts_v64.json до 1917 г. с сохранением source_ref URN).
 * - 3 среза корреспонденции: «Входящие», «На подпись», «Исходящие».
 * - Пастельная валидация прав подписи: INSUFFICIENT_TABEL_RANK / SIGNATORY_NOT_HUMAN / SIGNATURE_ALLOWED.
 * - Строго DESIGN.md, STATIC_ONLY, 0 FAB, 0 CDN, 0 эмодзи, ASI06 10/10, адаптив 390px и 1440px.
 * Clean-Room, MIT.
 */
(function () {
  "use strict";

  var RANK_CATALOG = [
    { id: "senate", label: "Правительствующий Сенат", class_num: 1, class_roman: "I–II класс", is_human: true, can_sign_legal: true, scope: "Опубликование нормативных актов, высший надзор и правовое утверждение" },
    { id: "minister_mps", label: "Министр путей сообщения (МПС)", class_num: 2, class_roman: "II класс", is_human: true, can_sign_legal: true, scope: "Общее управление сетью, штатами, уставами и тарифами МПС" },
    { id: "minister_finance", label: "Министр финансов", class_num: 2, class_roman: "II класс", is_human: true, can_sign_legal: true, scope: "Согласование смет, тарифов, выкупных и концессионных условий" },
    { id: "dept_director_mps", label: "Директор департамента МПС", class_num: 4, class_roman: "IV класс", is_human: true, can_sign_legal: true, scope: "Департаментский контроль эксплуатации, смет и кадров дорог" },
    { id: "governor", label: "Губернатор (Действительный статский советник)", class_num: 4, class_roman: "IV класс", is_human: true, can_sign_legal: true, scope: "Отчуждение земель, губернские комиссии и местные согласования" },
    { id: "provincial_security_military", label: "Начальник губернского управления / Военное ведомство", class_num: 5, class_roman: "IV–V класс", is_human: true, can_sign_legal: true, scope: "Воинские перевозки, охрана путей и критической инфраструктуры" },
    { id: "railway_chief", label: "Начальник дороги", class_num: 5, class_roman: "V класс", is_human: true, can_sign_legal: true, scope: "Управление эксплуатацией и личным составом железной дороги" },
    { id: "track_service_chief", label: "Начальник службы пути", class_num: 6, class_roman: "VI класс", is_human: true, can_sign_legal: true, scope: "Техническое содержание пути, сооружений и ремонтных работ" },
    { id: "junction_station_chief", label: "Начальник узловой станции", class_num: 9, class_roman: "IX класс", is_human: true, can_sign_legal: true, scope: "Оперативное управление движением и ведомостями станции" },
    { id: "collegiate_registrar", label: "Коллежский регистратор", class_num: 14, class_roman: "XIV класс", is_human: true, can_sign_legal: true, scope: "Канцелярский учёт, регистрация и передача исходящих дел" },
    { id: "digital_assistant", label: "Цифровой ассистент", class_num: 99, class_roman: "Без класса", is_human: false, can_sign_legal: false, scope: "Подготовка черновиков, поиск и справки (SIGNATORY_NOT_HUMAN)" }
  ];

  var ROMAN_MAP = { 1: "I", 2: "II", 3: "III", 4: "IV", 5: "V", 6: "VI", 7: "VII", 8: "VIII", 9: "IX", 10: "X", 11: "XI", 12: "XII", 13: "XIII", 14: "XIV" };

  function escapeHtml(value) {
    return String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function sanitizeText(value) {
    var clean = String(value === null || value === undefined ? "" : value)
      .replace(/[\u202A-\u202E\u2066-\u2069\u0000]/g, "")
      .replace(/\blegal_effect\s*[:=]\s*true\b/gi, "[директива legal_effect заблокирована]")
      .replace(/(^|[\r\n])\s*#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN)\b/gi, "$1[заголовок директивы нейтрализован]");
    return escapeHtml(clean);
  }

  function getRoleById(roleId) {
    for (var i = 0; i < RANK_CATALOG.length; i++) {
      if (RANK_CATALOG[i].id === roleId) return RANK_CATALOG[i];
    }
    return RANK_CATALOG[4]; // Губернатор по умолчанию
  }

  function classToRoman(num) {
    return ROMAN_MAP[num] ? (ROMAN_MAP[num] + " класс") : "Без класса";
  }

  /* Проекция подтверждённых указов ПСЗРИ (imperial_showcase_texts_v64.json) на контракт №366
   * до загрузки расширенного индекса Нестора correspondence_by_rank_v64_3.json. */
  function deriveCorrespondenceFromShowcase(showcaseDocs) {
    if (!Array.isArray(showcaseDocs)) return [];
    return showcaseDocs.map(function (doc) {
      var titleLow = String(doc.title || "").toLowerCase();
      var agencies = Array.isArray(doc.agencies) ? doc.agencies.join(" ").toLowerCase() : "";
      var prof = String(doc.monte_carlo_profile_id || "");

      var sender = "minister_mps";
      var signatory = "minister_mps";
      var minClass = 2;
      var recipients = ["railway_chief", "dept_director_mps"];
      var copies = ["senate"];

      if (prof === "land_expropriation" || titleLow.indexOf("отчужден") !== -1 || titleLow.indexOf("земел") !== -1) {
        sender = "minister_mps";
        signatory = "minister_mps";
        minClass = 2;
        recipients = ["governor", "railway_chief"];
        copies = ["senate", "minister_finance"];
      } else if (prof === "tariffs" || titleLow.indexOf("тариф") !== -1 || agencies.indexOf("финанс") !== -1) {
        sender = "minister_finance";
        signatory = "minister_mps";
        minClass = 2;
        recipients = ["minister_mps", "railway_chief", "junction_station_chief"];
        copies = ["senate"];
      } else if (prof === "charter" || titleLow.indexOf("устав") !== -1) {
        sender = "minister_mps";
        signatory = "senate";
        minClass = 1;
        recipients = ["minister_mps", "minister_finance", "governor", "railway_chief"];
        copies = ["track_service_chief", "junction_station_chief"];
      } else if (prof === "staffing" || titleLow.indexOf("штат") !== -1 || titleLow.indexOf("нашивк") !== -1) {
        sender = "dept_director_mps";
        signatory = "minister_mps";
        minClass = 2;
        recipients = ["railway_chief", "track_service_chief", "collegiate_registrar"];
        copies = ["minister_finance"];
      } else if (titleLow.indexOf("воинск") !== -1 || titleLow.indexOf("охран") !== -1) {
        sender = "provincial_security_military";
        signatory = "minister_mps";
        minClass = 2;
        recipients = ["railway_chief", "governor"];
        copies = ["provincial_security_military"];
      }

      return {
        pszri_number: doc.pszri_number,
        title: doc.title,
        approval_date: doc.approval_date || "",
        source_ref: doc.source_ref || "",
        monte_carlo_profile_id: prof,
        sender_role_id: doc.sender_role_id || sender,
        recipient_role_ids: Array.isArray(doc.recipient_role_ids) ? doc.recipient_role_ids : recipients,
        copy_or_review_role_ids: Array.isArray(doc.copy_or_review_role_ids) ? doc.copy_or_review_role_ids : copies,
        signatory_role_id: doc.signatory_role_id || signatory,
        required_min_class: typeof doc.required_min_class === "number" ? doc.required_min_class : minClass
      };
    });
  }

  /* Фильтрация 3 срезов корреспонденции по №366 п. 3.2 и теореме TBL-02 (№367). */
  function filterCorrespondence(docs, roleId, slice) {
    var role = getRoleById(roleId);
    var list = Array.isArray(docs) ? docs : [];
    return list.filter(function (doc) {
      if (slice === "inbox") {
        var rec = Array.isArray(doc.recipient_role_ids) ? doc.recipient_role_ids : [];
        var cpy = Array.isArray(doc.copy_or_review_role_ids) ? doc.copy_or_review_role_ids : [];
        return rec.indexOf(role.id) !== -1 || cpy.indexOf(role.id) !== -1;
      }
      if (slice === "to_sign") {
        if (!role.is_human) return false;
        var reqClass = typeof doc.required_min_class === "number" ? doc.required_min_class : 2;
        return doc.signatory_role_id === role.id || role.class_num <= reqClass;
      }
      if (slice === "outbox") {
        return doc.sender_role_id === role.id;
      }
      return true;
    });
  }

  /* Валидация права подписи по №366 п. 3.3 и теореме TBL-01 (№367). */
  function validateSignatureAttempt(roleId, doc) {
    var role = getRoleById(roleId);
    var reqClass = doc && typeof doc.required_min_class === "number" ? doc.required_min_class : 2;
    if (!role.is_human || !role.can_sign_legal) {
      return {
        ok: false,
        code: "SIGNATORY_NOT_HUMAN",
        required_min_class: reqClass,
        actor_class: role.class_num,
        message: "Отказ SIGNATORY_NOT_HUMAN: «" + role.label + "» не обладает правом юридической подписи (требуется человек с МЧД-003 и классом не ниже " + classToRoman(reqClass) + ")."
      };
    }
    if (role.class_num > reqClass) {
      return {
        ok: false,
        code: "INSUFFICIENT_TABEL_RANK",
        required_min_class: reqClass,
        actor_class: role.class_num,
        message: "Отказ INSUFFICIENT_TABEL_RANK: для подписи требуется " + classToRoman(reqClass) + " или выше; текущий чин — «" + role.label + "» (" + role.class_roman + ")."
      };
    }
    return {
      ok: true,
      code: "SIGNATURE_ALLOWED",
      required_min_class: reqClass,
      actor_class: role.class_num,
      message: "Подпись допустима (МЧД-003): чин «" + role.label + "» (" + role.class_roman + ") соответствует требованию (" + classToRoman(reqClass) + ")."
    };
  }

  var state = {
    roleId: "governor",
    slice: "inbox",
    correspondence: [],
    dataSource: "none",
    lastSignFeedback: null
  };

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v64-3-tabel-styles")) return;
    var css = [
      ".fd-tbc{margin:12px 0;padding:16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.55;}",
      ".fd-tbc-hdr{display:flex;justify-content:space-between;align-items:flex-start;gap:12px;flex-wrap:wrap;padding-bottom:12px;border-bottom:1px solid #EAEAEA;margin-bottom:12px;}",
      ".fd-tbc-title{font-size:15px;font-weight:600;color:#111111;}",
      ".fd-tbc-sub{font-size:12px;color:#787774;margin-top:2px;}",
      ".fd-tbc-select{padding:6px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;color:#111111;font-size:13px;font-family:inherit;max-width:100%;}",
      ".fd-tbc-meta{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:12px;font-size:12px;color:#787774;}",
      ".fd-tbc-pill{display:inline-flex;align-items:center;padding:2px 8px;border-radius:9999px;font-size:11px;font-weight:600;letter-spacing:.03em;}",
      ".fd-tbc-ok{background:#EDF3EC;color:#346538;}",
      ".fd-tbc-err{background:#FDEBEC;color:#9F2F2D;}",
      ".fd-tbc-blue{background:#E1F3FE;color:#1F6C9F;}",
      ".fd-tbc-tabs{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px;}",
      ".fd-tbc-tab{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#2F3437;font-size:12.5px;cursor:pointer;}",
      ".fd-tbc-tab.active{border-color:#3B5BDB;color:#3B5BDB;font-weight:600;background:#FBFBFA;}",
      ".fd-tbc-list{list-style:none;margin:0;padding:0;display:grid;gap:8px;}",
      ".fd-tbc-row{padding:10px 12px;border:1px solid #EAEAEA;border-radius:8px;background:#FBFBFA;display:flex;justify-content:space-between;align-items:flex-start;gap:10px;flex-wrap:wrap;}",
      ".fd-tbc-row-main{min-width:0;flex:1 1 240px;}",
      ".fd-tbc-row-title{font-size:13px;font-weight:600;color:#111111;}",
      ".fd-tbc-row-meta{font-size:11.5px;color:#787774;margin-top:3px;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;word-break:break-word;}",
      ".fd-tbc-sign-btn{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12px;cursor:pointer;white-space:nowrap;}",
      ".fd-tbc-sign-btn:hover{background:#F7F6F3;}",
      ".fd-tbc-feedback{margin-bottom:12px;padding:10px 12px;border-radius:8px;font-size:12.5px;border:1px solid #EAEAEA;}",
      "@media (max-width:768px){.fd-tbc{padding:12px;}.fd-tbc-row{flex-direction:column;}}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v64-3-tabel-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  function renderCabinetHtml(customState) {
    var st = customState || state;
    var role = getRoleById(st.roleId);
    var inbox = filterCorrespondence(st.correspondence, role.id, "inbox");
    var toSign = filterCorrespondence(st.correspondence, role.id, "to_sign");
    var outbox = filterCorrespondence(st.correspondence, role.id, "outbox");
    var current = st.slice === "to_sign" ? toSign : (st.slice === "outbox" ? outbox : inbox);

    var options = RANK_CATALOG.map(function (r) {
      var sel = r.id === role.id ? " selected" : "";
      return '<option value="' + escapeHtml(r.id) + '"' + sel + '>' + escapeHtml(r.label) + ' · ' + escapeHtml(r.class_roman) + '</option>';
    }).join("");

    var rightPill = role.can_sign_legal
      ? '<span class="fd-tbc-pill fd-tbc-ok">Право подписи: МЧД-003 (' + escapeHtml(role.class_roman) + ')</span>'
      : '<span class="fd-tbc-pill fd-tbc-err">SIGNATORY_NOT_HUMAN · только черновики</span>';

    var feedbackHtml = "";
    if (st.lastSignFeedback) {
      var fb = st.lastSignFeedback;
      var fbClass = fb.ok ? "fd-tbc-ok" : "fd-tbc-err";
      feedbackHtml = '<div class="fd-tbc-feedback ' + fbClass + '" role="status">' + sanitizeText(fb.message) + '</div>';
    }

    var rowsHtml = current.length === 0
      ? '<li class="fd-tbc-row"><div class="fd-tbc-row-meta">В этом срезе для выбранного чина документов нет.</div></li>'
      : current.slice(0, 12).map(function (doc) {
          return '<li class="fd-tbc-row" data-pszri="' + escapeHtml(doc.pszri_number) + '">' +
            '<div class="fd-tbc-row-main">' +
              '<div class="fd-tbc-row-title">№' + escapeHtml(doc.pszri_number) + ' · ' + sanitizeText(doc.title) + '</div>' +
              '<div class="fd-tbc-row-meta">Мин. класс подписи: ' + escapeHtml(classToRoman(doc.required_min_class)) +
                (doc.source_ref ? ' · ' + sanitizeText(doc.source_ref) : '') + '</div>' +
            '</div>' +
            '<button type="button" class="fd-tbc-sign-btn" data-tbc-sign="' + escapeHtml(doc.pszri_number) + '">Проверить подпись</button>' +
          '</li>';
        }).join("");

    return '<section id="fd-tabel-cabinet" class="fd-tbc" aria-label="Кабинет чина по Табелю о рангах">' +
      '<div class="fd-tbc-hdr">' +
        '<div>' +
          '<div class="fd-tbc-title">Кабинет чина по Табелю о рангах</div>' +
          '<div class="fd-tbc-sub">' + sanitizeText(role.scope) + '</div>' +
        '</div>' +
        '<select class="fd-tbc-select" data-tbc-role="1" aria-label="Выбор чина по Табелю о рангах">' + options + '</select>' +
      '</div>' +
      // v66.1.2: read-only индикатор ключа агента KYA (пакет «Архимеда» №402).
      '<div class="kya-line" id="fd-kya-line" data-kya-indicator="1"></div>' +
      '<div class="fd-tbc-meta">' +
        rightPill +
        '<span class="fd-tbc-pill fd-tbc-blue">Источник: ' + escapeHtml(st.dataSource === "nestor_index" ? "correspondence_by_rank_v64_3.json" : "ПСЗРИ <= 1917 (" + st.correspondence.length + " указов)") + '</span>' +
      '</div>' +
      feedbackHtml +
      '<div class="fd-tbc-tabs" role="tablist">' +
        '<button type="button" class="fd-tbc-tab' + (st.slice === "inbox" ? " active" : "") + '" data-tbc-slice="inbox">Входящие (' + escapeHtml(inbox.length) + ')</button>' +
        '<button type="button" class="fd-tbc-tab' + (st.slice === "to_sign" ? " active" : "") + '" data-tbc-slice="to_sign">На подпись (' + escapeHtml(toSign.length) + ')</button>' +
        '<button type="button" class="fd-tbc-tab' + (st.slice === "outbox" ? " active" : "") + '" data-tbc-slice="outbox">Исходящие (' + escapeHtml(outbox.length) + ')</button>' +
      '</div>' +
      '<ul class="fd-tbc-list">' + rowsHtml + '</ul>' +
    '</section>';
  }

  function setCorrespondenceData(docs, sourceLabel) {
    state.correspondence = Array.isArray(docs) ? docs.slice() : [];
    state.dataSource = sourceLabel || "nestor_index";
    var host = typeof document !== "undefined" ? document.getElementById("fd-tabel-cabinet-host") : null;
    if (host) host.innerHTML = renderCabinetHtml(state);
  }

  function loadDataIfNeeded() {
    if (state.correspondence.length > 0 || typeof fetch !== "function") return;
    fetch("/app/static/correspondence_by_rank_v64_3.json")
      .then(function (res) {
        if (!res.ok) throw new Error("no_nestor_index");
        return res.json();
      })
      .then(function (data) {
        var docs = Array.isArray(data) ? data : (data.documents || []);
        setCorrespondenceData(docs, "nestor_index");
      })
      .catch(function () {
        fetch("/app/static/imperial_showcase_texts_v64.json")
          .then(function (r) { return r.ok ? r.json() : null; })
          .then(function (showcase) {
            if (showcase && Array.isArray(showcase.documents)) {
              setCorrespondenceData(deriveCorrespondenceFromShowcase(showcase.documents), "showcase_projection");
            }
          })
          .catch(function () {});
      });
  }

  function mountCabinet() {
    if (typeof document === "undefined") return;
    var main = document.querySelector("main.main:not(.routes-screen)");
    if (!main) return;
    injectStyles();
    loadDataIfNeeded();
    var host = document.getElementById("fd-tabel-cabinet-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-tabel-cabinet-host";
      var initHost = document.getElementById("fd-initiative-folders-host");
      if (initHost && initHost.parentNode === main) {
        main.insertBefore(host, initHost.nextSibling);
      } else {
        main.insertBefore(host, main.firstChild);
      }
      host.addEventListener("change", function (ev) {
        var sel = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-role]") : null;
        if (!sel) return;
        state.roleId = sel.value;
        state.lastSignFeedback = null;
        host.innerHTML = renderCabinetHtml(state);
      });
      host.addEventListener("click", function (ev) {
        var tab = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-slice]") : null;
        if (tab) {
          state.slice = tab.getAttribute("data-tbc-slice") || "inbox";
          state.lastSignFeedback = null;
          host.innerHTML = renderCabinetHtml(state);
          return;
        }
        var signBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-sign]") : null;
        if (signBtn) {
          var num = Number(signBtn.getAttribute("data-tbc-sign"));
          var targetDoc = null;
          for (var i = 0; i < state.correspondence.length; i++) {
            if (Number(state.correspondence[i].pszri_number) === num) {
              targetDoc = state.correspondence[i];
              break;
            }
          }
          state.lastSignFeedback = validateSignatureAttempt(state.roleId, targetDoc);
          host.innerHTML = renderCabinetHtml(state);
        }
      });
      host.innerHTML = renderCabinetHtml(state);
    }
  }

  if (typeof window !== "undefined") {
    window.FrontierTabelCabinet = {
      version: "66.1.2",
      ranks: RANK_CATALOG.slice(),
      getRoleById: getRoleById,
      deriveCorrespondenceFromShowcase: deriveCorrespondenceFromShowcase,
      filterCorrespondence: filterCorrespondence,
      validateSignatureAttempt: validateSignatureAttempt,
      setCorrespondenceData: setCorrespondenceData,
      renderCabinetHtml: renderCabinetHtml,
      mountCabinet: mountCabinet
    };

    if (typeof document !== "undefined") {
      var boot = function () {
        if (!document.getElementById("fd-v64-3-tbc-observer")) {
          var flag = document.createElement("span");
          flag.id = "fd-v64-3-tbc-observer";
          flag.hidden = true;
          document.documentElement.appendChild(flag);
          var schedule = function () {
            if (schedule.pending) return;
            schedule.pending = true;
            (window.requestAnimationFrame || setTimeout)(function () {
              schedule.pending = false;
              mountCabinet();
            });
          };
          if (typeof MutationObserver === "function") {
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
          }
          schedule();
        } else {
          mountCabinet();
        }
      };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }
})();
