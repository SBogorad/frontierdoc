/* FrontierDoc v66.5.1 — UX-слой Слоя II по Архитектурному запросу №409 и Директиве №410.
 *
 * Включает:
 * 1. Таксономию 4 базовых групп документов (без финансового класса) и реквизиты Слоя II
 *    (UUID, commit_chain, registrable, автоматический mutable, рубильник agent_processing_allowed).
 * 2. Строгое разделение потоков «Инициатива» (созданные + на подписание) и «Исполнение»
 *    (на согласование, ознакомление, исполнение поручений).
 * 3. UX-переключатель графа доверенностей при создании связанного документа (без ручных ACL):
 *    - Режим А: «Открыть исполнителю доступ к исходному документу / цепочке» (INHERIT_CHAIN)
 *    - Режим Б: «Ограничить доступ только текущим поручением» (ISOLATE_CURRENT)
 *    + абсолютные инварианты No Privilege Escalation, SIGNATORY_NOT_HUMAN, AGENT_PROCESSING_FORBIDDEN, MANDATE_REVOKED.
 * 4. Сценарий «честной сверки» обратного импорта (3 явных выбора, 0 скрытых автоисправлений).
 *
 * Строго minimalist-ui / DESIGN.md, STATIC_ONLY, 0 FAB, 0 градиентов, 0 теней, 0 CDN,
 * без сырых HTML-вставок и диалоговых окон (только document.createElement + textContent), адаптив 390-412 px.
 * Clean-Room, MIT. Слой I (ADR-001) не затрагивается.
 */
(function () {
  "use strict";

  var TAXONOMY = {
    INFORMATIONAL: {
      label: "Информационно-справочные",
      kinds: [
        { id: "letter", label: "Письмо", entity_class: "informal" },
        { id: "memo_report", label: "Записка / справка / отчёт", entity_class: "informal" },
        { id: "greeting", label: "Поздравление", entity_class: "informal" },
        { id: "notice", label: "Уведомление", entity_class: "informal" }
      ]
    },
    ORGANIZATIONAL: {
      label: "Организационно-распорядительные",
      kinds: [
        { id: "order", label: "Поручение", entity_class: "record" },
        { id: "decree", label: "Приказ", entity_class: "record" },
        { id: "directive", label: "Распоряжение", entity_class: "record" },
        { id: "act", label: "Акт", entity_class: "record" },
        { id: "protocol", label: "Протокол", entity_class: "record" },
        { id: "charter", label: "Устав", entity_class: "rule" },
        { id: "regulation", label: "Положение", entity_class: "rule" },
        { id: "instruction", label: "Инструкция", entity_class: "rule" },
        { id: "recommendation", label: "Рекомендация", entity_class: "informal" },
        { id: "decision", label: "Решение", entity_class: "record" },
        { id: "resolution", label: "Постановление", entity_class: "record" }
      ]
    },
    PERSONNEL: {
      label: "По личному составу",
      kinds: [
        { id: "application", label: "Заявление", entity_class: "informal" },
        { id: "hr_order", label: "Кадровый приказ", entity_class: "record" }
      ]
    },
    TECHNICAL: {
      label: "Производственно-технические",
      kinds: [
        { id: "tech_spec", label: "Техническое задание", entity_class: "record" },
        { id: "tech_act", label: "Технический акт", entity_class: "record" },
        { id: "tech_process", label: "Технический процесс", entity_class: "record" },
        { id: "tech_norm", label: "Технический норматив", entity_class: "rule" }
      ]
    }
  };

  /* Онтологические классы (ГОСТ Р 7.0.97-2025 / ISO 9001), синхронно с
     config/layer2_document_schema_v65.json (entity_classes / kind_to_entity_class). */
  var ENTITY_CLASS_LABELS = {
    rule: "Правило на будущее",
    record: "Запись / факт из прошлого",
    informal: "Нестрогая переписка"
  };

  function entityClassFor(group, kind) {
    var grp = TAXONOMY[group];
    if (!grp) return null;
    for (var i = 0; i < grp.kinds.length; i++) {
      if (grp.kinds[i].id === kind) return grp.kinds[i].entity_class || null;
    }
    return null;
  }

  var MUTABLE_STATUSES = ["draft", "rework"];
  var ALL_PERMS = ["read", "comment", "approve", "execute", "sign", "delegate"];

  function validateDocument(doc) {
    if (!doc || typeof doc !== "object") return { ok: false, code: "INVALID_DOCUMENT" };
    if (doc.group === "FINANCIAL") return { ok: false, code: "FINANCIAL_CLASS_EXCLUDED" };
    var grp = TAXONOMY[doc.group];
    if (!grp) return { ok: false, code: "INVALID_DOCUMENT_GROUP" };
    var kindOk = grp.kinds.some(function (k) { return k.id === doc.kind; });
    if (!kindOk) return { ok: false, code: "INVALID_DOCUMENT_KIND" };
    if (typeof doc.agent_processing_allowed !== "boolean") {
      return { ok: false, code: "MISSING_AGENT_PROCESSING_FLAG" };
    }
    var status = doc.lifecycle_status || "draft";
    var mutable = MUTABLE_STATUSES.indexOf(status) !== -1;
    return {
      ok: true,
      document: Object.assign({}, doc, {
        lifecycle_status: status,
        mutable: mutable
      })
    };
  }

  function setRegistrable(doc, registrable) {
    var status = (doc && doc.lifecycle_status) || "draft";
    if (MUTABLE_STATUSES.indexOf(status) === -1) {
      return { ok: false, code: "REGISTRABLE_LOCKED_AFTER_DRAFT" };
    }
    return { ok: true, document: Object.assign({}, doc, { registrable: Boolean(registrable) }) };
  }

  function routeWorkspaceStream(action) {
    if (action === "created" || action === "signing") return { ok: true, stream: "initiative" };
    if (action === "approval" || action === "review" || action === "execute_order") return { ok: true, stream: "execution" };
    return { ok: false, code: "UNKNOWN_ACTION" };
  }

  function delegateAccess(parentMandate, targetActor, requestedPerms, mode) {
    if (!parentMandate || parentMandate.revoked) {
      return { ok: false, code: "MANDATE_REVOKED" };
    }
    var parentPerms = Array.isArray(parentMandate.permissions) ? parentMandate.permissions : [];
    var req = Array.isArray(requestedPerms) ? requestedPerms : [];
    var isAgent = targetActor && targetActor.kind === "agent";

    for (var i = 0; i < req.length; i++) {
      if (ALL_PERMS.indexOf(req[i]) === -1) return { ok: false, code: "INVALID_PERMISSION" };
    }
    if (isAgent && req.indexOf("sign") !== -1) {
      return { ok: false, code: "SIGNATORY_NOT_HUMAN" };
    }
    for (var j = 0; j < req.length; j++) {
      if (parentPerms.indexOf(req[j]) === -1) return { ok: false, code: "NO_PRIVILEGE_ESCALATION" };
    }
    if (mode !== "INHERIT_CHAIN" && mode !== "ISOLATE_CURRENT" && mode !== "GENERAL_CONTOUR") {
      return { ok: false, code: "INVALID_DELEGATION_MODE" };
    }
    var visibleDocs = (mode === "INHERIT_CHAIN" || mode === "GENERAL_CONTOUR")
      ? (Array.isArray(parentMandate.visible_doc_ids) ? parentMandate.visible_doc_ids.slice() : [])
      : [];

    return {
      ok: true,
      mandate: {
        actor_id: targetActor.id,
        actor_kind: isAgent ? "agent" : "human",
        unit: targetActor.unit || "Отдел",
        permissions: req.slice(),
        mode: mode,
        visible_doc_ids: visibleDocs,
        current_doc_id: targetActor.current_doc_id || null,
        revoked: false,
        signatory_flag: isAgent ? "SIGNATORY_NOT_HUMAN" : "MCHD_003_ELIGIBLE"
      }
    };
  }

  function revokeMandate(mandate) {
    return Object.assign({}, mandate, { revoked: true });
  }

  function evaluateAccess(doc, mandate, requestedPerm) {
    if (!mandate || mandate.revoked) return { ok: false, code: "MANDATE_REVOKED" };
    if (mandate.actor_kind === "agent" && !doc.agent_processing_allowed) {
      return { ok: false, code: "AGENT_PROCESSING_FORBIDDEN" };
    }
    if (mandate.actor_kind === "agent" && requestedPerm === "sign") {
      return { ok: false, code: "SIGNATORY_NOT_HUMAN" };
    }
    var visible = Array.isArray(mandate.visible_doc_ids) ? mandate.visible_doc_ids : [];
    if (doc.uuid !== mandate.current_doc_id && visible.indexOf(doc.uuid) === -1) {
      return { ok: false, code: "CHAIN_ISOLATED" };
    }
    var perms = Array.isArray(mandate.permissions) ? mandate.permissions : [];
    if (perms.indexOf(requestedPerm) === -1) {
      return { ok: false, code: "NO_PRIVILEGE_ESCALATION" };
    }
    return { ok: true, code: "ALLOW" };
  }

  function reconcileImport(originalBlocks, importedBlocks, choice) {
    var orig = Array.isArray(originalBlocks) ? originalBlocks : [];
    var imp = Array.isArray(importedBlocks) ? importedBlocks : [];
    var maxLen = Math.max(orig.length, imp.length);
    var diffs = [];
    for (var i = 0; i < maxLen; i++) {
      var oText = orig[i] ? String(orig[i].text || "") : "";
      var iText = imp[i] ? String(imp[i].text || "") : "";
      if (oText !== iText) {
        diffs.push({ index: i, original: oText, imported: iText });
      }
    }
    if (diffs.length === 0) {
      return { status: "IDENTICAL", silent_autofix: false, diffs: [], working_blocks: orig.slice(), divergence_flag: false };
    }
    if (!choice) {
      return {
        status: "NEEDS_USER_CHOICE",
        silent_autofix: false,
        diffs: diffs,
        choices: ["REJECT_IMPORT", "REPLACE_WORKING_COPY", "MARK_DIVERGENCE"]
      };
    }
    if (choice === "REJECT_IMPORT") {
      return { status: "REJECTED", silent_autofix: false, diffs: diffs, working_blocks: orig.slice(), divergence_flag: false };
    }
    if (choice === "REPLACE_WORKING_COPY") {
      return { status: "REPLACED", silent_autofix: false, diffs: diffs, working_blocks: imp.slice(), divergence_flag: false };
    }
    if (choice === "MARK_DIVERGENCE") {
      return { status: "MARKED_DIVERGENCE", silent_autofix: false, diffs: diffs, working_blocks: orig.slice(), divergence_flag: true };
    }
    return { status: "INVALID_CHOICE", silent_autofix: false, diffs: diffs };
  }

  /* Вспомогательные DOM-конструкторы (только безопасный DOM API) */
  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function clearNode(node) {
    while (node.firstChild) node.removeChild(node.firstChild);
  }

  var state = {
    activeStream: "initiative",
    delegationMode: "INHERIT_CHAIN",
    importStatus: null,
    docs: [
      {
        uuid: "doc-upravlenie-001",
        group: "ORGANIZATIONAL",
        kind: "directive",
        title: "Распоряжение Управления о графике контроля узла",
        lifecycle_status: "signing",
        mutable: false,
        registrable: true,
        agent_processing_allowed: false,
        stream_action: "signing",
        unit: "Управление",
        blocks: [{ text: "Пункт 1. Проверить готовность узла до 15 числа." }]
      },
      {
        uuid: "doc-sluzhba-002",
        group: "ORGANIZATIONAL",
        kind: "order",
        title: "Поручение Службы на подготовку сводки Отделом",
        lifecycle_status: "draft",
        mutable: true,
        registrable: false,
        agent_processing_allowed: true,
        stream_action: "execute_order",
        unit: "Служба",
        blocks: [{ text: "Пункт 1. Собрать данные по исполнению без изменения сроков." }]
      }
    ]
  };

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v65-layer2-styles")) return;
    var css = [
      ".fd-l2{margin:12px 0;padding:16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.5;}",
      ".fd-l2-hdr{display:flex;justify-content:space-between;align-items:center;gap:10px;flex-wrap:wrap;padding-bottom:10px;border-bottom:1px solid #EAEAEA;margin-bottom:12px;}",
      ".fd-l2-title{font-size:15px;font-weight:600;color:#111111;}",
      ".fd-l2-tabs{display:flex;gap:8px;flex-wrap:wrap;margin-bottom:12px;}",
      ".fd-l2-tab{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#2F3437;font-size:13px;cursor:pointer;}",
      ".fd-l2-tab.active{border-color:#3B5BDB;color:#3B5BDB;font-weight:600;background:#FBFBFA;}",
      ".fd-l2-list{list-style:none;margin:0 0 12px 0;padding:0;display:grid;gap:8px;}",
      ".fd-l2-row{padding:10px 12px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;}",
      ".fd-l2-row-top{display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;}",
      ".fd-l2-doc-title{font-weight:600;font-size:13.5px;color:#111111;}",
      ".fd-l2-meta{font-size:12px;color:#787774;margin-top:4px;}",
      ".fd-l2-pill{display:inline-flex;align-items:center;padding:2px 8px;border-radius:9999px;font-size:11px;font-weight:600;}",
      ".fd-l2-ok{background:#EDF3EC;color:#346538;}",
      ".fd-l2-stop{background:#FDEBEC;color:#9F2F2D;}",
      ".fd-l2-box{padding:12px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;margin-top:10px;}",
      ".fd-l2-btn{padding:5px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12.5px;cursor:pointer;}",
      ".fd-l2-btn-row{display:flex;gap:8px;flex-wrap:wrap;margin-top:8px;}",
      "@media (max-width:520px){.fd-l2{padding:12px;}}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v65-layer2-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  function renderPanel(host) {
    clearNode(host);
    var root = el("section", "fd-l2");
    root.id = "fd-layer2-v65-panel";
    root.setAttribute("aria-label", "Модель документа Слоя II и граф доверенностей v65.0");

    var hdr = el("div", "fd-l2-hdr");
    hdr.appendChild(el("div", "fd-l2-title", "Слой II (v65.0): Инициатива / Исполнение и граф доверенностей"));
    hdr.appendChild(el("span", "fd-l2-pill fd-l2-ok", "4 группы · STATIC_ONLY"));
    root.appendChild(hdr);

    var tabs = el("div", "fd-l2-tabs");
    [
      { id: "initiative", label: "Инициатива (созданные и на подписание)" },
      { id: "execution", label: "Исполнение (согласование и поручения)" }
    ].forEach(function (t) {
      var b = el("button", "fd-l2-tab" + (state.activeStream === t.id ? " active" : ""), t.label);
      b.type = "button";
      b.addEventListener("click", function () {
        state.activeStream = t.id;
        renderPanel(host);
      });
      tabs.appendChild(b);
    });
    root.appendChild(tabs);

    var ul = el("ul", "fd-l2-list");
    state.docs.forEach(function (doc) {
      var routed = routeWorkspaceStream(doc.stream_action);
      if (!routed.ok || routed.stream !== state.activeStream) return;
      var li = el("li", "fd-l2-row");
      var top = el("div", "fd-l2-row-top");
      top.appendChild(el("span", "fd-l2-doc-title", doc.title));
      var flagBtn = el("button", "fd-l2-pill " + (doc.agent_processing_allowed ? "fd-l2-ok" : "fd-l2-stop"),
        doc.agent_processing_allowed ? "Обработка агентами: Допускается" : "Обработка агентами: Не допускается");
      flagBtn.type = "button";
      flagBtn.addEventListener("click", function () {
        doc.agent_processing_allowed = !doc.agent_processing_allowed;
        renderPanel(host);
      });
      top.appendChild(flagBtn);
      li.appendChild(top);
      var entityClass = entityClassFor(doc.group, doc.kind);
      li.appendChild(el("div", "fd-l2-meta",
        TAXONOMY[doc.group].label + " · " + (doc.mutable ? "изменяемый" : "неизменяемый") +
        " · " + (doc.registrable ? "регистрируемый" : "нерегистрируемый") +
        " · класс: " + (ENTITY_CLASS_LABELS[entityClass] || entityClass)));
      ul.appendChild(li);
    });
    root.appendChild(ul);

    /* UX-переключатель графа доверенностей без ручных таблиц ACL */
    var delBox = el("div", "fd-l2-box");
    delBox.appendChild(el("div", "fd-l2-doc-title", "Создание связанного документа · Граф доверенностей (Управление → Служба → Отдел)"));
    var delRow = el("div", "fd-l2-btn-row");
    [
      { id: "INHERIT_CHAIN", label: "Открыть исполнителю доступ к исходному документу / цепочке" },
      { id: "ISOLATE_CURRENT", label: "Ограничить доступ только текущим поручением" }
    ].forEach(function (m) {
      var b = el("button", "fd-l2-tab" + (state.delegationMode === m.id ? " active" : ""), m.label);
      b.type = "button";
      b.addEventListener("click", function () {
        state.delegationMode = m.id;
        renderPanel(host);
      });
      delRow.appendChild(b);
    });
    delBox.appendChild(delRow);
    delBox.appendChild(el("div", "fd-l2-meta",
      state.delegationMode === "INHERIT_CHAIN"
        ? "Режим А: Отдел видит полную цепочку [Управление] → [Служба] → [Отдел]. Агенты: SIGNATORY_NOT_HUMAN."
        : "Режим Б: Граф оборван — Отдел видит только [Служба] → [Отдел] (исходный документ Управления скрыт)."));
    root.appendChild(delBox);

    /* Сценарий «честной сверки» обратного импорта */
    var impBox = el("div", "fd-l2-box");
    impBox.appendChild(el("div", "fd-l2-doc-title", "Честная сверка обратного импорта (скрытое автоисправление запрещено)"));
    var impRow = el("div", "fd-l2-btn-row");
    [
      { id: "REJECT_IMPORT", label: "Отказаться от импорта" },
      { id: "REPLACE_WORKING_COPY", label: "Заместить рабочую версию" },
      { id: "MARK_DIVERGENCE", label: "Установить флаг расхождений" }
    ].forEach(function (ch) {
      var b = el("button", "fd-l2-btn", ch.label);
      b.type = "button";
      b.addEventListener("click", function () {
        var res = reconcileImport(
          [{ text: "Исходный пункт 1" }],
          [{ text: "Изменённый в редакторе пункт 1" }],
          ch.id
        );
        state.importStatus = "Выбор зафиксирован: " + res.status + " (флаг расхождений: " + (res.divergence_flag ? "да" : "нет") + ").";
        renderPanel(host);
      });
      impRow.appendChild(b);
    });
    impBox.appendChild(impRow);
    if (state.importStatus) {
      impBox.appendChild(el("div", "fd-l2-meta", state.importStatus));
    }
    root.appendChild(impBox);

    host.appendChild(root);
  }

  function mountPanel() {
    if (typeof document === "undefined") return;
    var main = document.querySelector("main.main:not(.routes-screen)");
    if (!main) return;
    injectStyles();
    var host = document.getElementById("fd-layer2-v65-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-layer2-v65-host";
      main.appendChild(host);
      renderPanel(host);
    }
  }

  if (typeof window !== "undefined") {
    window.FrontierLayer2V65 = {
      version: "66.5.1",
      taxonomy: TAXONOMY,
      entityClassFor: entityClassFor,
      entityClassLabels: ENTITY_CLASS_LABELS,
      validateDocument: validateDocument,
      setRegistrable: setRegistrable,
      routeWorkspaceStream: routeWorkspaceStream,
      delegateAccess: delegateAccess,
      revokeMandate: revokeMandate,
      evaluateAccess: evaluateAccess,
      reconcileImport: reconcileImport,
      mountPanel: mountPanel
    };

    if (typeof document !== "undefined") {
      var boot = function () {
        if (!document.getElementById("fd-v65-l2-observer")) {
          var marker = document.createElement("span");
          marker.id = "fd-v65-l2-observer";
          marker.hidden = true;
          document.documentElement.appendChild(marker);
          var schedule = function () {
            if (schedule.pending) return;
            schedule.pending = true;
            (window.requestAnimationFrame || setTimeout)(function () {
              schedule.pending = false;
              mountPanel();
            });
          };
          if (typeof MutationObserver === "function") {
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
          }
          schedule();
        } else {
          mountPanel();
        }
      };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }
})();
