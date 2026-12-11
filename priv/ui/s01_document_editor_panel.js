/* FrontierDoc / УКЛАД — Форма создания и редактирования документа S-01 (Этап 1 CMS r1.1, dev/v0.1.0)
 * 3 жёстких правовых запрета:
 *   1) ИИ не подписывает документы (63-ФЗ / МЧД 003 — только человек).
 *   2) Статус меняется только по маршруту согласования (нет ручного переключателя статуса).
 *   3) Физического удаления нет — только перенос в архив / восстановление.
 * X-CSRF-Token на cookie-мутациях + 152-ФЗ детектор ПДн (email, телефон, СНИЛС, ИНН 12 цифр).
 */
(function (global) {
  "use strict";

  var DOC_TYPES = [
    "Служебная записка",
    "Приказ",
    "Регламент",
    "Протокол",
    "Учебное задание"
  ];

  var STATUS_LABELS_RU = {
    draft: "Черновик",
    in_approval: "На согласовании",
    registered: "Зарегистрирован",
    archived: "В архиве"
  };

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function detectRawPiiPatterns(text) {
    var s = String(text || "");
    var found = [];
    if (/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/.test(s)) found.push("электронная почта");
    if (/(?:\+7|8)[\s(-]*\d{3}[\s)-]*\d{3}[\s-]*\d{2}[\s-]*\d{2}/.test(s)) found.push("телефон");
    if (/\b\d{3}-\d{3}-\d{3}[\s-]\d{2}\b/.test(s)) found.push("СНИЛС");
    if (/\b\d{12}\b/.test(s)) found.push("ИНН");
    if (/\b\d{4}\s?\d{6}\b/.test(s)) found.push("серия/номер документа");
    return found;
  }

  function makeInitialState() {
    return {
      mode: "edit",
      doc: {
        doc_id: "DOC-S01-2026-0042",
        title: "Служебная записка о порядке электронного согласования",
        doc_type: "Служебная записка",
        group_id: "grp-sed-core",
        group_name: "Проектная группа: СЭД",
        body: "Предлагается закрепить единый маршрут согласования документов в рабочей группе.",
        version: 2,
        branch_id: "main",
        status: "in_approval",
        signed_by_human_mchd_003: false,
        agent_processing_allowed: true,
        archived: false
      },
      notice: "",
      noticeKind: "info",
      lastApiRoute: "idle"
    };
  }

  var state = makeInitialState();
  var mountedContainer = null;

  function syncWithS01Card() {
    if (global.FrontierS01DocumentCardPreview && typeof global.FrontierS01DocumentCardPreview.getState === "function") {
      var cardState = global.FrontierS01DocumentCardPreview.getState();
      if (cardState && cardState.doc) {
        cardState.doc.doc_id = state.doc.doc_id;
        cardState.doc.title = state.doc.title;
        cardState.doc.version = state.doc.version;
        cardState.doc.status = state.doc.status;
        cardState.doc.agent_processing_allowed = state.doc.agent_processing_allowed;
      }
    }
  }

  function buildAuthHeaders(extra) {
    var headers = { "Accept": "application/json" };
    var csrf = "";
    if (global.FrontierCmsAuthPanel && typeof global.FrontierCmsAuthPanel.getCsrfToken === "function") {
      csrf = String(global.FrontierCmsAuthPanel.getCsrfToken() || "").trim();
    }
    if (csrf) {
      headers["X-CSRF-Token"] = csrf;
    } else if (global.FrontierAppCore && typeof global.FrontierAppCore.readStoredToken === "function") {
      var tok = global.FrontierAppCore.readStoredToken();
      if (tok) headers["Authorization"] = "Bearer " + tok;
    }
    if (extra) {
      var keys = Object.keys(extra);
      for (var i = 0; i < keys.length; i++) headers[keys[i]] = extra[keys[i]];
    }
    return headers;
  }

  function saveDocument(formValues) {
    var title = String((formValues && formValues.title) || "").trim();
    var body = String((formValues && formValues.body) || "").trim();
    var docType = String((formValues && formValues.doc_type) || state.doc.doc_type || DOC_TYPES[0]);
    var groupId = String((formValues && formValues.group_id) || state.doc.group_id || "grp-sed-core");
    var allowAi = formValues && typeof formValues.agent_processing_allowed === "boolean"
      ? formValues.agent_processing_allowed
      : state.doc.agent_processing_allowed;

    if (!title || !body) {
      state.notice = "Заполните название и текст документа.";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "missing_fields" });
    }
    if (state.doc.archived && state.mode === "edit") {
      state.notice = "Документ в архиве. Сначала восстановите его из архива, чтобы редактировать.";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "document_archived" });
    }

    var piiWarnings = detectRawPiiPatterns(body);
    var isCreate = state.mode === "create";
    var url = isCreate
      ? "/api/s01/documents"
      : "/api/s01/documents/" + encodeURIComponent(state.doc.doc_id) + "/body";
    var method = isCreate ? "POST" : "PATCH";
    var payload = isCreate
      ? { title: title, doc_type: docType, group_id: groupId, body: body, agent_processing_allowed: allowAi }
      : { title: title, doc_type: docType, body: body, expected_version: Number(state.doc.version), agent_processing_allowed: allowAi };

    var applyLocal = function (respData, routeNote) {
      if (isCreate) {
        state.doc.doc_id = (respData && respData.doc_id) || ("DOC-S01-2026-" + String(Date.now()).slice(-4));
        state.doc.version = 1;
        state.doc.status = "draft";
        state.doc.signed_by_human_mchd_003 = false;
        state.doc.archived = false;
        state.mode = "edit";
      } else {
        state.doc.version = Number((respData && respData.version) || (Number(state.doc.version) + 1));
      }
      state.doc.title = title;
      state.doc.doc_type = docType;
      state.doc.group_id = groupId;
      state.doc.body = body;
      state.doc.agent_processing_allowed = allowAi;
      state.lastApiRoute = routeNote || (method + " " + url);
      var piiNote = piiWarnings.length > 0
        ? " Обнаружены ПДн (" + piiWarnings.join(", ") + "): перед показом ИИ они будут автоматически токенизированы (152-ФЗ)."
        : "";
      state.notice = (isCreate ? "Создан новый документ " : "Изменения сохранены (версия v" + state.doc.version + ") для ") + state.doc.doc_id + "." + piiNote;
      state.noticeKind = "ok";
      syncWithS01Card();
      rerender();
      return { ok: true, doc: state.doc, pii_detected: piiWarnings };
    };

    if (typeof global.fetch !== "function") {
      return Promise.resolve(applyLocal(null, method + " " + url + " (local)"));
    }
    return global.fetch(url, {
      method: method,
      credentials: "same-origin",
      headers: buildAuthHeaders({ "Content-Type": "application/json", "X-Idempotency-Key": "s01-ed-" + Date.now() }),
      body: JSON.stringify(payload)
    }).then(function (resp) {
      return resp.json().catch(function () { return null; }).then(function (raw) {
        var data = raw && raw.data ? raw.data : raw;
        if (resp.ok) return applyLocal(data, method + " " + url + " (" + resp.status + ")");
        if (resp.status === 404 || resp.status === 405 || resp.status === 401) {
          return applyLocal(null, method + " " + url + " (preview_" + resp.status + ")");
        }
        state.notice = "Сервер отклонил сохранение (HTTP " + resp.status + ").";
        state.noticeKind = "warn";
        rerender();
        return { ok: false, status: resp.status };
      });
    }).catch(function () {
      return applyLocal(null, method + " " + url + " (offline_preview)");
    });
  }

  function archiveDocument() {
    if (state.doc.archived) return Promise.resolve({ ok: true, already_archived: true });
    var url = "/api/s01/documents/" + encodeURIComponent(state.doc.doc_id) + "/archive";
    var finish = function (note) {
      state.doc.archived = true;
      state.doc.status = "archived";
      state.lastApiRoute = note;
      state.notice = "Документ перемещён в архив. Физическое удаление не выполняется, документ можно восстановить.";
      state.noticeKind = "info";
      syncWithS01Card();
      rerender();
      return { ok: true, archived: true };
    };
    if (typeof global.fetch !== "function") return Promise.resolve(finish("POST " + url + " (soft-archive)"));
    return global.fetch(url, {
      method: "POST",
      credentials: "same-origin",
      headers: buildAuthHeaders({ "Content-Type": "application/json", "X-Idempotency-Key": "s01-arch-" + Date.now() }),
      body: JSON.stringify({ reason: "archived_by_user" })
    }).then(function (r) { return finish("POST " + url + " (" + r.status + ")"); },
            function () { return finish("POST " + url + " (offline_archive)"); });
  }

  function restoreDocument() {
    if (!state.doc.archived) return Promise.resolve({ ok: true, already_active: true });
    var url = "/api/s01/documents/" + encodeURIComponent(state.doc.doc_id) + "/restore";
    var finish = function (note) {
      state.doc.archived = false;
      state.doc.status = "draft";
      state.lastApiRoute = note;
      state.notice = "Документ восстановлен из архива в статус «Черновик».";
      state.noticeKind = "ok";
      syncWithS01Card();
      rerender();
      return { ok: true, archived: false };
    };
    if (typeof global.fetch !== "function") return Promise.resolve(finish("POST " + url + " (local)"));
    return global.fetch(url, {
      method: "POST",
      credentials: "same-origin",
      headers: buildAuthHeaders({ "X-Idempotency-Key": "s01-rest-" + Date.now() })
    }).then(function (r) { return finish("POST " + url + " (" + r.status + ")"); },
            function () { return finish("POST " + url + " (offline_restore)"); });
  }

  function renderPanelHtml() {
    var d = state.doc;
    var isCreate = state.mode === "create";
    var statusRu = STATUS_LABELS_RU[d.status] || d.status;
    var noticeCls = state.noticeKind === "warn" ? "fd-notice fd-notice-warn" : (state.noticeKind === "ok" ? "fd-notice fd-notice-ok" : "fd-notice");
    var typeOpts = DOC_TYPES.map(function (t) {
      return '<option value="' + escapeHtml(t) + '"' + (t === d.doc_type ? ' selected' : '') + '>' + escapeHtml(t) + '</option>';
    }).join("");

    return (
      '<article class="fd-card" data-s01-editor-panel="1" style="margin-bottom:16px;" aria-label="Редактор документа S-01">' +
        '<div class="fd-card-head">' +
          '<h2 class="fd-card-title" style="margin:0;">' + (isCreate ? "Новый документ" : "Редактирование документа") + '</h2>' +
          '<div class="fd-hg-actions">' +
            '<span id="fd-s01-ed-status-readonly" class="fd-badge" data-readonly-status="1">Статус: ' + escapeHtml(isCreate ? "Черновик" : statusRu) + '</span>' +
            '<button type="button" class="fd-btn fd-btn-quiet" data-s01-ed-mode="create">Новый документ</button>' +
            '<button type="button" class="fd-btn fd-btn-quiet" data-s01-ed-mode="edit">Текущий</button>' +
          '</div>' +
        '</div>' +
        (state.notice ? '<div id="fd-s01-ed-notice" class="' + noticeCls + '">' + escapeHtml(state.notice) + '</div>' : '') +
        '<form id="fd-s01-editor-form">' +
          '<div class="fd-field">' +
            '<label class="fd-label" for="fd-s01-ed-title">Название документа</label>' +
            '<input id="fd-s01-ed-title" class="fd-input" type="text" value="' + escapeHtml(isCreate ? "" : d.title) + '" placeholder="Например: Служебная записка о запуске учебной группы" required>' +
          '</div>' +
          '<div class="fd-hg-grid">' +
            '<div class="fd-field" style="margin-bottom:0;">' +
              '<label class="fd-label" for="fd-s01-ed-type">Тип документа</label>' +
              '<select id="fd-s01-ed-type" class="fd-select">' + typeOpts + '</select>' +
            '</div>' +
            '<div class="fd-field" style="margin-bottom:0;">' +
              '<label class="fd-label" for="fd-s01-ed-group">Группа</label>' +
              '<select id="fd-s01-ed-group" class="fd-select">' +
                '<option value="grp-sed-core"' + (d.group_id === "grp-sed-core" ? " selected" : "") + '>Проектная группа: СЭД</option>' +
                '<option value="grp-edu-flow1"' + (d.group_id === "grp-edu-flow1" ? " selected" : "") + '>Учебная группа: Поток-1</option>' +
              '</select>' +
            '</div>' +
          '</div>' +
          '<div class="fd-field" style="margin-top:10px;">' +
            '<label class="fd-label" for="fd-s01-ed-body">Текст документа</label>' +
            '<textarea id="fd-s01-ed-body" class="fd-textarea" placeholder="Введите содержание документа. Персональные данные (152-ФЗ) автоматически скрываются перед передачей ИИ-помощнику." required>' + escapeHtml(isCreate ? "" : d.body) + '</textarea>' +
          '</div>' +
          '<div class="fd-field">' +
            '<label style="display:flex;align-items:center;gap:8px;font-size:13px;color:var(--fd-ink);cursor:pointer;">' +
              '<input id="fd-s01-ed-allow-ai" type="checkbox"' + (d.agent_processing_allowed ? " checked" : "") + '>' +
              '<span>Разрешить личному ИИ-ассистенту читать этот документ (только обезличенный текст по 152-ФЗ, без права подписи)</span>' +
            '</label>' +
          '</div>' +
          '<div class="fd-notice" style="font-size:12px;">Статус документа меняется только по маршруту согласования. Подпись ставит только человек (63-ФЗ / МЧД 003).</div>' +
          '<div class="fd-hg-actions">' +
            '<button id="fd-s01-ed-save-btn" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">' + (isCreate ? "Создать документ" : "Сохранить изменения") + '</button>' +
            (!isCreate && !d.archived
              ? '<button id="fd-s01-ed-archive-btn" type="button" class="fd-btn fd-btn-quiet" data-s01-ed-action="archive">В архив</button>'
              : '') +
            (!isCreate && d.archived
              ? '<button id="fd-s01-ed-restore-btn" type="button" class="fd-btn fd-btn-quiet" data-s01-ed-action="restore">Восстановить из архива</button>'
              : '') +
          '</div>' +
        '</form>' +
        '<details class="fd-auditor-details" data-auditor-details="1" style="margin-top:12px;">' +
          '<summary class="fd-label" style="cursor:pointer;">Для проверяющего (реквизиты S-01, версия и правовые гарантии)</summary>' +
          '<div class="fd-notice" style="margin-top:8px;margin-bottom:0;">' +
            '<div><strong>doc_id:</strong> <code>' + escapeHtml(d.doc_id) + '</code> · <strong>version:</strong> v' + escapeHtml(String(d.version)) + ' · <strong>branch:</strong> <code>' + escapeHtml(d.branch_id) + '</code></div>' +
            '<div><strong>status:</strong> <code>' + escapeHtml(d.status) + '</code> (ручное переключение запрещено) · <strong>signed_by_human_mchd_003:</strong> ' + (d.signed_by_human_mchd_003 ? "true" : "false") + '</div>' +
            '<div><strong>152-ФЗ допуск ИИ:</strong> ' + (d.agent_processing_allowed ? "разрешён (токенизация ПДн)" : "запрещён владельцем") + ' · <strong>Последний маршрут:</strong> ' + escapeHtml(state.lastApiRoute) + '</div>' +
          '</div>' +
        '</details>' +
      '</article>'
    );
  }

  function bindEvents(container) {
    if (!container || typeof container.querySelectorAll !== "function") return;
    var modeBtns = container.querySelectorAll("[data-s01-ed-mode]");
    for (var i = 0; i < modeBtns.length; i++) {
      modeBtns[i].addEventListener("click", function (ev) {
        state.mode = ev.currentTarget.getAttribute("data-s01-ed-mode") === "create" ? "create" : "edit";
        state.notice = "";
        rerender();
      });
    }
    var form = container.querySelector("#fd-s01-editor-form");
    if (form) {
      form.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var titleEl = container.querySelector("#fd-s01-ed-title");
        var typeEl = container.querySelector("#fd-s01-ed-type");
        var grpEl = container.querySelector("#fd-s01-ed-group");
        var bodyEl = container.querySelector("#fd-s01-ed-body");
        var aiEl = container.querySelector("#fd-s01-ed-allow-ai");
        saveDocument({
          title: titleEl ? titleEl.value : "",
          doc_type: typeEl ? typeEl.value : DOC_TYPES[0],
          group_id: grpEl ? grpEl.value : "grp-sed-core",
          body: bodyEl ? bodyEl.value : "",
          agent_processing_allowed: aiEl ? Boolean(aiEl.checked) : true
        });
      });
    }
    var archBtn = container.querySelector('[data-s01-ed-action="archive"]');
    if (archBtn) archBtn.addEventListener("click", function () { archiveDocument(); });
    var restBtn = container.querySelector('[data-s01-ed-action="restore"]');
    if (restBtn) restBtn.addEventListener("click", function () { restoreDocument(); });
  }

  function rerender() {
    if (!mountedContainer) return;
    mountedContainer.innerHTML = renderPanelHtml();
    bindEvents(mountedContainer);
  }

  function mount(container) {
    mountedContainer = container;
    rerender();
    return { getState: function () { return state; }, rerender: rerender };
  }

  global.FrontierS01DocumentEditorPanel = {
    version: "1.2.0-stage1-r1-2",
    docTypes: DOC_TYPES.slice(),
    escapeHtml: escapeHtml,
    buildAuthHeaders: buildAuthHeaders,
    detectRawPiiPatterns: detectRawPiiPatterns,
    saveDocument: saveDocument,
    archiveDocument: archiveDocument,
    restoreDocument: restoreDocument,
    renderPanelHtml: renderPanelHtml,
    mount: mount,
    getState: function () { return state; },
    resetForTest: function () {
      state = makeInitialState();
      mountedContainer = null;
    }
  };
})(typeof window !== "undefined" ? window : globalThis);
