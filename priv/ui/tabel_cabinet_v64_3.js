/* FrontierDoc v66.5.0 — UI-часть «Кабинет чина по Табелю о рангах» (Задачи №366, №788).
 *
 * Выполняет требования Документа №366 (раздел 3), Акта №367 (TBL-01, TBL-02) и ТЗ №788 (раздел 3):
 * - 11 ролей: 6 ролей вертикали МПС (II–XIV классы) + 5 межведомственных/региональных ролей.
 * - Контракт индекса correspondence_by_rank_v64_3.json с автономной проекцией по ПСЗРИ <= 1917.
 * - 3 среза корреспонденции: «Входящие», «На подпись», «Исходящие».
 * - Пастельная валидация прав подписи: INSUFFICIENT_TABEL_RANK / SIGNATORY_NOT_HUMAN / SIGNATURE_ALLOWED.
 * - Ридер полных текстов указов (ТЗ №788): кнопка «Читать» (data-tbc-read="<num>"),
 *   ленивый fetch("/app/static/fulltexts/pszri_<num>.json") с кэшированием в памяти сессии,
 *   переключатель «Подлинник / Современная орфография», честный офлайн-фолбэк на
 *   imperial_showcase_texts_v64.json с явной плашкой при verbatim_truncated === true.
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
  var TRUNCATED_BANNER_TEXT = "Показан фрагмент (4 200 симв. из архива); полный текст доступен онлайн";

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

  function formatCharCount(count) {
    var n = Number(count);
    if (!isFinite(n) || n < 0) n = 0;
    return String(Math.floor(n)).replace(/\B(?=(\d{3})+(?!\d))/g, " ");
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
    lastSignFeedback: null,
    reader: {
      open: false,
      loading: false,
      pszriNumber: null,
      ortho: "verbatim",
      doc: null,
      error: null
    }
  };

  /* Кэш полных текстов в памяти сессии (лениво, строго по клику на «Читать»)
   * и кэш офлайн-витрины imperial_showcase_texts_v64.json для фолбэка. */
  var fulltextCache = Object.create(null);
  var showcaseDocsCache = null;

  function normalizeReaderDoc(raw, sourceKind, metaDoc) {
    if (!raw || typeof raw !== "object") return null;
    var textVerbatim = typeof raw.text_verbatim === "string" ? raw.text_verbatim : "";
    var textModern = typeof raw.text_modern_orthography === "string" && raw.text_modern_orthography.trim().length > 0
      ? raw.text_modern_orthography
      : null;
    var truncated = raw.verbatim_truncated === true || raw.truncated === true;
    var charCount = typeof raw.verbatim_char_count === "number" && raw.verbatim_char_count >= 0
      ? raw.verbatim_char_count
      : textVerbatim.length;

    return {
      pszri_number: Number(raw.pszri_number || (metaDoc && metaDoc.pszri_number) || 0),
      title: raw.title || (metaDoc && metaDoc.title) || "",
      approval_date: raw.approval_date || (metaDoc && metaDoc.approval_date) || "",
      publication_date: raw.publication_date || "",
      source_ref: raw.source_ref || (metaDoc && metaDoc.source_ref) || "",
      text_verbatim: textVerbatim,
      text_modern_orthography: textModern,
      verbatim_char_count: charCount,
      truncated: truncated,
      verbatim_truncated: truncated,
      text_sha256: raw.text_sha256 || "",
      source_kind: sourceKind
    };
  }

  function findMetaDoc(pszriNum) {
    var target = Number(pszriNum);
    for (var i = 0; i < state.correspondence.length; i++) {
      if (Number(state.correspondence[i].pszri_number) === target) {
        return state.correspondence[i];
      }
    }
    return null;
  }

  function rerenderHost() {
    var host = typeof document !== "undefined" ? document.getElementById("fd-tabel-cabinet-host") : null;
    if (host) host.innerHTML = renderCabinetHtml(state);
  }

  function fetchShowcaseFallback(pszriNum) {
    var target = Number(pszriNum);
    var resolveFromList = function (docs) {
      if (!Array.isArray(docs)) return null;
      for (var i = 0; i < docs.length; i++) {
        if (Number(docs[i].pszri_number) === target) {
          return normalizeReaderDoc(docs[i], "showcase_fallback", findMetaDoc(target));
        }
      }
      return null;
    };

    if (Array.isArray(showcaseDocsCache)) {
      return Promise.resolve(resolveFromList(showcaseDocsCache));
    }
    if (typeof fetch !== "function") {
      return Promise.resolve(null);
    }
    return fetch("/app/static/imperial_showcase_texts_v64.json")
      .then(function (res) {
        if (!res || !res.ok) return null;
        return res.json();
      })
      .then(function (data) {
        var docs = data && Array.isArray(data.documents) ? data.documents : (Array.isArray(data) ? data : null);
        if (docs) showcaseDocsCache = docs;
        return resolveFromList(docs);
      })
      .catch(function () {
        return null;
      });
  }

  /* Ленивая загрузка полного текста по клику «Читать» (ТЗ №788 разд. 3 и 4):
   * 1) кэш памяти сессии; 2) fetch("/app/static/fulltexts/pszri_<num>.json");
   * 3) честный офлайн-фолбэк на imperial_showcase_texts_v64.json. */
  function openReader(pszriNum) {
    var num = Number(pszriNum);
    if (!isFinite(num) || num <= 0) {
      state.reader = {
        open: true,
        loading: false,
        pszriNumber: null,
        ortho: "verbatim",
        doc: null,
        error: "Некорректный номер указа ПСЗРИ."
      };
      rerenderHost();
      return Promise.resolve(null);
    }

    var key = String(num);
    if (fulltextCache[key]) {
      state.reader = {
        open: true,
        loading: false,
        pszriNumber: num,
        ortho: "verbatim",
        doc: fulltextCache[key],
        error: null
      };
      rerenderHost();
      return Promise.resolve(fulltextCache[key]);
    }

    state.reader = {
      open: true,
      loading: true,
      pszriNumber: num,
      ortho: "verbatim",
      doc: null,
      error: null
    };
    rerenderHost();

    var url = "/app/static/fulltexts/pszri_" + encodeURIComponent(key) + ".json";
    var fetchFulltext = typeof fetch === "function"
      ? fetch(url)
          .then(function (res) {
            if (!res || !res.ok) throw new Error("fulltext_unavailable");
            return res.json();
          })
          .then(function (data) {
            if (!data || typeof data.text_verbatim !== "string" || data.text_verbatim.length === 0) {
              throw new Error("fulltext_invalid");
            }
            return normalizeReaderDoc(data, "fulltext", findMetaDoc(num));
          })
      : Promise.reject(new Error("no_fetch"));

    return fetchFulltext
      .catch(function () {
        return fetchShowcaseFallback(num);
      })
      .then(function (doc) {
        if (state.reader.pszriNumber !== num || !state.reader.open) {
          return doc;
        }
        if (doc) {
          fulltextCache[key] = doc;
          state.reader = {
            open: true,
            loading: false,
            pszriNumber: num,
            ortho: "verbatim",
            doc: doc,
            error: null
          };
        } else {
          state.reader = {
            open: true,
            loading: false,
            pszriNumber: num,
            ortho: "verbatim",
            doc: null,
            error: "Текст указа №" + key + " недоступен ни в каталоге полных текстов, ни в офлайн-витрине."
          };
        }
        rerenderHost();
        return doc;
      });
  }

  function closeReader() {
    state.reader = {
      open: false,
      loading: false,
      pszriNumber: null,
      ortho: "verbatim",
      doc: null,
      error: null
    };
    rerenderHost();
  }

  function setReaderOrtho(mode) {
    if (!state.reader.open) return;
    state.reader.ortho = mode === "modern" ? "modern" : "verbatim";
    rerenderHost();
  }

  function clearReaderCache() {
    fulltextCache = Object.create(null);
    showcaseDocsCache = null;
  }

  function getReaderState() {
    return {
      open: state.reader.open,
      loading: state.reader.loading,
      pszriNumber: state.reader.pszriNumber,
      ortho: state.reader.ortho,
      doc: state.reader.doc,
      error: state.reader.error
    };
  }

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v64-3-tabel-styles")) return;
    var css = [
      ".fd-tbc{margin:12px 0;padding:16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.6;}",
      ".fd-tbc-hdr{display:flex;justify-content:space-between;align-items:flex-start;gap:12px;flex-wrap:wrap;padding-bottom:12px;border-bottom:1px solid #EAEAEA;margin-bottom:12px;}",
      ".fd-tbc-title{font-size:15px;font-weight:600;color:#111111;}",
      ".fd-tbc-sub{font-size:12px;color:#787774;margin-top:2px;}",
      ".fd-tbc-select{padding:6px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;color:#111111;font-size:13px;font-family:inherit;max-width:100%;}",
      ".fd-tbc-meta{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin-bottom:12px;font-size:12px;color:#787774;}",
      ".fd-tbc-pill{display:inline-flex;align-items:center;padding:2px 8px;border-radius:9999px;font-size:11px;font-weight:600;letter-spacing:.03em;}",
      ".fd-tbc-ok{background:#EDF3EC;color:#346538;}",
      ".fd-tbc-warn{background:#FBF3DB;color:#956400;}",
      ".fd-tbc-err{background:#FDEBEC;color:#9F2F2D;}",
      ".fd-tbc-blue{background:#E1F3FE;color:#1F6C9F;}",
      ".fd-tbc-tabs{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:12px;}",
      ".fd-tbc-tab{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#2F3437;font-size:12.5px;cursor:pointer;}",
      ".fd-tbc-tab.active{border-color:#1F6C9F;color:#1F6C9F;font-weight:600;background:#FBFBFA;}",
      ".fd-tbc-list{list-style:none;margin:0;padding:0;display:grid;gap:8px;}",
      ".fd-tbc-row{padding:10px 12px;border:1px solid #EAEAEA;border-radius:8px;background:#FBFBFA;display:flex;justify-content:space-between;align-items:flex-start;gap:10px;flex-wrap:wrap;}",
      ".fd-tbc-row-main{min-width:0;flex:1 1 240px;}",
      ".fd-tbc-row-title{font-size:13px;font-weight:600;color:#111111;}",
      ".fd-tbc-row-meta{font-size:11.5px;color:#787774;margin-top:3px;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;word-break:break-word;}",
      ".fd-tbc-row-actions{display:flex;flex-wrap:wrap;gap:6px;align-items:center;}",
      ".fd-tbc-read-btn,.fd-tbc-sign-btn{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12px;cursor:pointer;white-space:nowrap;}",
      ".fd-tbc-read-btn{border-color:#1F6C9F;color:#1F6C9F;font-weight:600;}",
      ".fd-tbc-read-btn:hover,.fd-tbc-sign-btn:hover{background:#F7F6F3;}",
      ".fd-tbc-feedback{margin-bottom:12px;padding:10px 12px;border-radius:8px;font-size:12.5px;border:1px solid #EAEAEA;}",
      ".fd-tbc-reader{box-sizing:border-box;width:100%;max-width:100%;overflow:hidden;margin:12px 0;padding:14px 16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;}",
      ".fd-tbc-reader-hdr{box-sizing:border-box;width:100%;max-width:100%;display:flex;justify-content:space-between;align-items:flex-start;gap:10px;flex-wrap:wrap;padding-bottom:10px;border-bottom:1px solid #EAEAEA;margin-bottom:10px;}",
      ".fd-tbc-reader-hdr-main{min-width:0;flex:1 1 240px;}",
      ".fd-tbc-reader-title{font-size:14.5px;font-weight:600;color:#111111;overflow-wrap:anywhere;}",
      ".fd-tbc-reader-attrs{font-size:11.5px;color:#666562;margin-top:4px;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;overflow-wrap:anywhere;word-break:break-word;}",
      ".fd-tbc-reader-controls{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-bottom:10px;}",
      ".fd-tbc-ortho-btn,.fd-tbc-close-btn{padding:4px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#2F3437;font-size:12px;cursor:pointer;flex:0 0 auto;white-space:nowrap;}",
      ".fd-tbc-ortho-btn.active{border-color:#1F6C9F;color:#1F6C9F;font-weight:600;background:#FBFBFA;}",
      ".fd-tbc-reader-banner{margin-bottom:10px;padding:8px 12px;border:1px solid #EAEAEA;border-radius:6px;font-size:12.5px;background:#FBF3DB;color:#956400;}",
      ".fd-tbc-reader-body{box-sizing:border-box;width:100%;max-width:100%;max-height:60vh;overflow-x:hidden;overflow-y:auto;padding:12px 14px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;color:#111111;font-size:13.5px;line-height:1.65;white-space:pre-wrap;overflow-wrap:anywhere;word-break:break-word;}",
      "@media (max-width:768px){.fd-tbc{padding:12px;}.fd-tbc-row{flex-direction:column;}.fd-tbc-row-actions{width:100%;}.fd-tbc-reader{padding:12px;}.fd-tbc-reader-body{max-height:55vh;font-size:13px;}}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v64-3-tabel-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  var DECREE_READABLE_TITLES = {
    "3055": "Общий Устав российских железных дорог 1885 г.",
    "37636": "О серебряных нашивках машинистам Николаевской ж.д.",
    "5309": "Устав общества потребителей Привислянской ж.д.",
    "2605": "Устав общества Владикавказской железной дороги",
    "14193": "Высочайше утверждённое положение (№14193)",
    "1904": "Штат Сибирской воздухоплавательной роты (1904 г.)",
    "259": "Мнение Департамента государственной экономии (№259)",
    "8796": "Высочайше утверждённое положение Комитета министров (№8796)",
    "2830": "Положение Комитета по делам Царства Польского (№2830)",
    "49816": "Именной указ Сенату по Министерству юстиции (№49816)",
    "1744": "Положение Комитета министров от 2 октября 1885 г. (№1744)",
    "3056": "Высочайше утверждённое положение Военного совета (№3056)",
    "26050": "Высочайше утверждённое положение Военного совета (№26050)",
    "26051": "Высочайшее постановление по Великому княжеству Финляндскому",
    "6076": "Высочайше утверждённое мнение Государственного совета (№6076)",
    "25659": "Дополнения Устава Общества русских трубопрокатных заводов",
    "14150": "Положение Комитета министров и Департамента гос. экономии (№14150)",
    "8040": "Высочайшее повеление по Министерству финансов (1898 г.)",
    "779": "Мнение Департамента государственной экономии (№779)",
    "1007": "Положение о военных училищах (Военный совет, №1007)",
    "1218": "Сенатский указ МВД о разрешениях на перепечатку в газетах",
    "1530": "Высочайше утверждённый штат Первого кадетского корпуса",
    "2090": "Мнение Департамента государственной экономии (№2090)",
    "4007": "Положение об обязательствах с торгов между казной и частными лицами",
    "4058": "Именной указ Сенату о льготе жителям Новороссийских губерний",
    "4223": "Положение Комитета министров о мерах в Закавказском крае",
    "4616": "Положение Комитета министров о переселении черниговских казаков",
    "9100": "Высочайшее повеление по Министерству юстиции (№9100)"
  };

  function formatDecreeTitle(doc) {
    if (!doc || typeof doc !== "object") return "Указ ПСЗРИ";
    var num = doc.pszri_number != null ? String(doc.pszri_number) : "";
    if (num && Object.prototype.hasOwnProperty.call(DECREE_READABLE_TITLES, num)) {
      return DECREE_READABLE_TITLES[num];
    }
    var raw = String(doc.title || "").replace(/\s+/g, " ").trim();
    return raw || (num ? ("Указ №" + num) : "Указ ПСЗРИ");
  }

  function stripCorpusFrontmatter(rawText) {
    var s = String(rawText || "").replace(/\r\n?/g, "\n").trim();
    if (!s) return "";
    for (var pass = 0; pass < 3; pass++) {
      if (!/^#\s*(?:ПСЗРИ|Полное собрание законов)(?=\s|\/|$)/i.test(s)) break;
      var sepMatch = /\n---\s*\n/.exec(s);
      if (sepMatch && sepMatch.index < 3000) {
        s = s.slice(sepMatch.index + sepMatch[0].length).trim();
        continue;
      }
      var inlineSep = /\s---\s+/.exec(s);
      if (inlineSep && inlineSep.index < 3000) {
        s = s.slice(inlineSep.index + inlineSep[0].length).trim();
        continue;
      }
      var fullHdr = /##\s*Полный текст\s*/i.exec(s);
      if (fullHdr && fullHdr.index < 3000) {
        s = s.slice(fullHdr.index + fullHdr[0].length).trim();
        continue;
      }
      break;
    }
    return s;
  }

  function formatDecreeTextForDisplay(rawText, isModern) {
    var s = stripCorpusFrontmatter(rawText);
    if (!s) return "";
    // Remove hyphenation across line breaks (e.g. "ГО-\nСУДАРСТВЕННОЙ" -> "ГОСУДАРСТВЕННОЙ")
    s = s.replace(/([А-Яа-яЁёІіѢѣѲѳѴѵ])-\s*\n\s*([А-Яа-яЁёІіѢѣѲѳѴѵ])/g, "$1$2");
    if (s.indexOf("\n\n") !== -1) {
      // Reflow narrow ~45-char OCR book columns into clean full-width paragraphs while keeping paragraph breaks
      var paras = s.split(/\n{2,}/).map(function (p) {
        return p.replace(/\s*\n\s*/g, " ").replace(/[ \t]{2,}/g, " ").trim();
      }).filter(Boolean);
      return paras.join("\n\n");
    }
    // Single-block text (e.g. modern orthography): glue broken hyphenated words and insert paragraph breaks
    s = s.replace(/([А-Яа-яЁё])-\s+([а-яё])/g, "$1$2");
    s = s.replace(/\s*\n\s*/g, " ").replace(/[ \t]{2,}/g, " ").trim();
    if (isModern || s.length > 500) {
      s = s.replace(/([.!?])\s+(?=(?:\d{1,2}\.\s+[А-ЯЁ]|[IVX]{1,4}\.\s+[А-ЯЁ]|От\s+\d|Соединенное\s+Присутствие|Государственный\s+Совет|Правительствующий\s+Сенат))/g, "$1\n\n");
    }
    return s;
  }

  function renderReaderHtml(reader) {
    if (!reader || !reader.open) return "";
    if (reader.loading) {
      return '<section id="fd-tbc-reader-panel" class="fd-tbc-reader" data-tbc-reader="1" data-tbc-loading="true" aria-label="Панель чтения указа">' +
        '<div class="fd-tbc-reader-hdr">' +
          '<div class="fd-tbc-reader-title">Загрузка текста указа №' + escapeHtml(reader.pszriNumber) + '...</div>' +
          '<button type="button" class="fd-tbc-close-btn" data-tbc-reader-close="1">Закрыть</button>' +
        '</div>' +
      '</section>';
    }
    if (reader.error || !reader.doc) {
      return '<section id="fd-tbc-reader-panel" class="fd-tbc-reader" data-tbc-reader="1" data-tbc-truncated="false" aria-label="Панель чтения указа">' +
        '<div class="fd-tbc-reader-hdr">' +
          '<div class="fd-tbc-reader-title">Указ №' + escapeHtml(reader.pszriNumber || "") + '</div>' +
          '<button type="button" class="fd-tbc-close-btn" data-tbc-reader-close="1">Закрыть</button>' +
        '</div>' +
        '<div class="fd-tbc-feedback fd-tbc-err" role="alert">' + sanitizeText(reader.error || "Текст недоступен.") + '</div>' +
      '</section>';
    }

    var doc = reader.doc;
    var isModern = reader.ortho === "modern";
    var hasModern = typeof doc.text_modern_orthography === "string" && doc.text_modern_orthography.length > 0;
    var activeText = isModern
      ? (hasModern ? formatDecreeTextForDisplay(doc.text_modern_orthography, true) : "Современная орфография для этого указа пока отсутствует; переключитесь на «Подлинник».")
      : formatDecreeTextForDisplay(doc.text_verbatim, false);
    var displayChars = isModern && hasModern ? doc.text_modern_orthography.length : (doc.verbatim_char_count || doc.text_verbatim.length);
    var isTruncated = doc.truncated === true || doc.verbatim_truncated === true;

    var bannerHtml = isTruncated
      ? '<div class="fd-tbc-reader-banner" data-tbc-truncated-banner="1" role="status">' + escapeHtml(TRUNCATED_BANNER_TEXT) + '</div>'
      : "";

    var datesParts = [];
    if (doc.approval_date) datesParts.push("Утв.: " + doc.approval_date);
    if (doc.publication_date) datesParts.push("Опубл.: " + doc.publication_date);

    return '<section id="fd-tbc-reader-panel" class="fd-tbc-reader" data-tbc-reader="1" data-tbc-pszri="' + escapeHtml(doc.pszri_number) + '" data-tbc-truncated="' + (isTruncated ? "true" : "false") + '" data-tbc-source-kind="' + escapeHtml(doc.source_kind) + '" aria-label="Панель чтения указа">' +
      '<div class="fd-tbc-reader-hdr">' +
        '<div class="fd-tbc-reader-hdr-main">' +
          '<div class="fd-tbc-reader-title">№' + escapeHtml(doc.pszri_number) + ' · ' + sanitizeText(formatDecreeTitle(doc)) + '</div>' +
          '<div class="fd-tbc-reader-attrs" data-tbc-reader-source-ref="1">' +
            (doc.source_ref ? sanitizeText(doc.source_ref) : "source_ref не указан") +
            (datesParts.length ? ' · ' + escapeHtml(datesParts.join(" · ")) : '') +
            ' · <span data-tbc-reader-chars="1">Объём: ' + escapeHtml(formatCharCount(displayChars)) + ' симв.</span>' +
          '</div>' +
        '</div>' +
        '<button type="button" class="fd-tbc-close-btn" data-tbc-reader-close="1">Закрыть</button>' +
      '</div>' +
      bannerHtml +
      '<div class="fd-tbc-reader-controls" role="group" aria-label="Выбор орфографии">' +
        '<button type="button" class="fd-tbc-ortho-btn' + (!isModern ? " active" : "") + '" data-tbc-ortho="verbatim" aria-pressed="' + (!isModern ? "true" : "false") + '">Подлинник</button>' +
        '<button type="button" class="fd-tbc-ortho-btn' + (isModern ? " active" : "") + '" data-tbc-ortho="modern" aria-pressed="' + (isModern ? "true" : "false") + '">Современная орфография</button>' +
        '<span class="fd-tbc-pill ' + (isTruncated ? "fd-tbc-warn" : "fd-tbc-ok") + '">' + (isTruncated ? "Офлайн-фрагмент" : "Полный текст") + '</span>' +
      '</div>' +
      '<div class="fd-tbc-reader-body" data-tbc-reader-body="1">' + sanitizeText(activeText) + '</div>' +
    '</section>';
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

    var readerHtml = renderReaderHtml(st.reader);

    var rowsHtml = current.length === 0
      ? '<li class="fd-tbc-row"><div class="fd-tbc-row-meta">В этом срезе для выбранного чина документов нет.</div></li>'
      : current.slice(0, 12).map(function (doc) {
          return '<li class="fd-tbc-row" data-pszri="' + escapeHtml(doc.pszri_number) + '">' +
            '<div class="fd-tbc-row-main">' +
              '<div class="fd-tbc-row-title">№' + escapeHtml(doc.pszri_number) + ' · ' + sanitizeText(formatDecreeTitle(doc)) + '</div>' +
              '<div class="fd-tbc-row-meta">Мин. класс подписи: ' + escapeHtml(classToRoman(doc.required_min_class)) +
                (doc.source_ref ? ' · ' + sanitizeText(doc.source_ref) : '') + '</div>' +
            '</div>' +
            '<div class="fd-tbc-row-actions">' +
              '<button type="button" class="fd-tbc-read-btn" data-tbc-read="' + escapeHtml(doc.pszri_number) + '">Читать</button>' +
              '<button type="button" class="fd-tbc-sign-btn" data-tbc-bpmn="' + escapeHtml(doc.pszri_number) + '">Схема BPMN</button>' +
              '<button type="button" class="fd-tbc-sign-btn" data-tbc-sign="' + escapeHtml(doc.pszri_number) + '">Проверить подпись</button>' +
            '</div>' +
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
      // v66.5.0: read-only индикатор ключа агента KYA (пакет «Архимеда» №402).
      '<div class="kya-line" id="fd-kya-line" data-kya-indicator="1"></div>' +
      '<div class="fd-tbc-meta">' +
        rightPill +
        '<span class="fd-tbc-pill fd-tbc-blue">Источник: ' + escapeHtml(st.dataSource === "nestor_index" ? "correspondence_by_rank_v64_3.json" : "ПСЗРИ <= 1917 (" + st.correspondence.length + " указов)") + '</span>' +
      '</div>' +
      feedbackHtml +
      readerHtml +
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
    rerenderHost();
  }

  /* Первичная загрузка строго метаданных: fulltexts/pszri_*.json НЕ загружаются до клика «Читать». */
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
              showcaseDocsCache = showcase.documents;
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
        rerenderHost();
      });
      host.addEventListener("click", function (ev) {
        var closeBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-reader-close]") : null;
        if (closeBtn) {
          closeReader();
          return;
        }
        var orthoBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-ortho]") : null;
        if (orthoBtn) {
          setReaderOrtho(orthoBtn.getAttribute("data-tbc-ortho") || "verbatim");
          return;
        }
        var readBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-read]") : null;
        if (readBtn) {
          openReader(readBtn.getAttribute("data-tbc-read"));
          return;
        }
        var bpmnBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-bpmn]") : null;
        if (bpmnBtn) {
          var bNum = Number(bpmnBtn.getAttribute("data-tbc-bpmn"));
          if (typeof window !== "undefined" && window.FrontierHistoricalBpmnCanvas && typeof window.FrontierHistoricalBpmnCanvas.openForDecree === "function") {
            window.FrontierHistoricalBpmnCanvas.openForDecree(bNum, findMetaDoc(bNum), state.correspondence);
          }
          return;
        }
        var tab = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-slice]") : null;
        if (tab) {
          state.slice = tab.getAttribute("data-tbc-slice") || "inbox";
          state.lastSignFeedback = null;
          rerenderHost();
          return;
        }
        var signBtn = ev.target && ev.target.closest ? ev.target.closest("[data-tbc-sign]") : null;
        if (signBtn) {
          var num = Number(signBtn.getAttribute("data-tbc-sign"));
          state.lastSignFeedback = validateSignatureAttempt(state.roleId, findMetaDoc(num));
          rerenderHost();
        }
      });
      if (typeof document.addEventListener === "function") {
        document.addEventListener("keydown", function (ev) {
          if (ev && ev.key === "Escape" && state.reader.open) {
            closeReader();
          }
        });
      }
      host.innerHTML = renderCabinetHtml(state);
    }
  }

  if (typeof window !== "undefined") {
    window.FrontierTabelCabinet = {
      version: "66.5.0",
      ranks: RANK_CATALOG.slice(),
      getRoleById: getRoleById,
      deriveCorrespondenceFromShowcase: deriveCorrespondenceFromShowcase,
      filterCorrespondence: filterCorrespondence,
      validateSignatureAttempt: validateSignatureAttempt,
      setCorrespondenceData: setCorrespondenceData,
      renderCabinetHtml: renderCabinetHtml,
      mountCabinet: mountCabinet,
      openReader: openReader,
      formatDecreeTitle: formatDecreeTitle,
      formatDecreeTextForDisplay: formatDecreeTextForDisplay,
      closeReader: closeReader,
      setReaderOrtho: setReaderOrtho,
      getReaderState: getReaderState,
      clearReaderCache: clearReaderCache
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
