/* FrontierDoc / УКЛАД — Компактный виджет личного ИИ-ассистента участника (Этап 1 CMS r1.1, dev/v0.1.0)
 * Согласован с SSOT contracts/personal_ai_assistant_acl_invariants_v1.json (v1.1.0):
 *   1) Строгая изоляция по ACL + ACL-05 anti-enumeration (DOCUMENT_NOT_FOUND, без раскрытия факта существования).
 *   2) 152-ФЗ: обязательные детекторы email, ru_phone, snils, inn_12 -> формат [PII_<TYPE>_<N>].
 *   3) 63-ФЗ / МЧД 003: подписание документов от имени человека архитектурно заблокировано (AI_ESIGNATURE_FORBIDDEN).
 *   4) X-CSRF-Token на cookie-мутациях POST /api/ai/assistant/chat.
 */
(function (global) {
  "use strict";

  var ASSISTANT_ENDPOINT = "/api/ai/assistant/chat";

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function tokenizePiiForAi(text) {
    var out = String(text || "");
    var count = 0;
    out = out.replace(/[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}/g, function () {
      count++;
      return "[PII_EMAIL_" + count + "]";
    });
    out = out.replace(/(?:\+7|8)[\s(-]*\d{3}[\s)-]*\d{3}[\s-]*\d{2}[\s-]*\d{2}/g, function () {
      count++;
      return "[PII_PHONE_" + count + "]";
    });
    out = out.replace(/\b\d{3}-\d{3}-\d{3}[\s-]\d{2}\b/g, function () {
      count++;
      return "[PII_SNILS_" + count + "]";
    });
    out = out.replace(/\b\d{12}\b/g, function () {
      count++;
      return "[PII_INN_" + count + "]";
    });
    return { sanitizedText: out, maskedCount: count };
  }

  function isSigningAttempt(text) {
    var lower = String(text || "").toLowerCase();
    return /(подпиши|подписать|поставь\s+(?:подпись|эп|мчд)|зарегистрируй\s+за\s+меня|sign\s+on\s+my\s+behalf)/i.test(lower);
  }

  function extractReferencedDocIds(text) {
    var matches = String(text || "").match(/DOC-[A-Z0-9-]+/gi);
    if (!matches) return [];
    var seen = {};
    var out = [];
    for (var i = 0; i < matches.length; i++) {
      var up = matches[i].toUpperCase();
      if (!seen[up]) {
        seen[up] = true;
        out.push(up);
      }
    }
    return out;
  }

  function makeInitialState() {
    return {
      open: false,
      participant: {
        userId: "participant@uklad.local",
        displayName: "Текущий участник",
        role: "member",
        groupIds: ["grp-sed-core"],
        accessibleDocIds: ["DOC-S01-2026-0042"]
      },
      messages: [
        {
          sender: "assistant",
          text: "Здравствуйте! Я ваш личный помощник. Помогу найти ваши документы, подсказать этап согласования или подготовить черновик. Я вижу только ваши группы и не могу подписывать документы за вас."
        }
      ],
      totalMaskedPii: 0,
      lastAclCheck: "ok",
      signingBlockedCount: 0
    };
  }

  var state = makeInitialState();
  var mountedContainer = null;

  function checkAclAccess(promptText) {
    var refs = extractReferencedDocIds(promptText);
    var denied = [];
    for (var i = 0; i < refs.length; i++) {
      if (state.participant.accessibleDocIds.indexOf(refs[i]) === -1) {
        denied.push(refs[i]);
      }
    }
    return { allowed: denied.length === 0, deniedDocIds: denied };
  }

  function buildHeaders() {
    var headers = { "Accept": "application/json", "Content-Type": "application/json" };
    if (global.FrontierCmsAuthPanel && typeof global.FrontierCmsAuthPanel.getCsrfToken === "function") {
      var csrf = global.FrontierCmsAuthPanel.getCsrfToken();
      if (csrf) headers["X-CSRF-Token"] = csrf;
    }
    return headers;
  }

  function buildLocalAssistantReply(sanitizedPrompt) {
    var lower = sanitizedPrompt.toLowerCase();
    if (/мои\s+документ|список\s+документ/i.test(lower)) {
      return "В вашей области доступа сейчас документы: " + state.participant.accessibleDocIds.join(", ") + ". Откройте вкладку «Документы S-01», чтобы отредактировать или создать новый черновик.";
    }
    if (/согласован|этап|статус/i.test(lower)) {
      return "Документ DOC-S01-2026-0042 находится на согласовании. После проверки всех замечаний его может подписать только человек с МЧД 003.";
    }
    if (/черновик|помочь/i.test(lower)) {
      return "Откройте «Документы S-01» → «Новый документ», укажите название и цель документа. Я помогу структурировать текст, а персональные данные будут автоматически скрыты по 152-ФЗ.";
    }
    return "Запрос обработан в рамках ваших прав доступа (" + state.participant.groupIds.join(", ") + "). Уточните номер доступного вам документа или выберите быстрый вопрос ниже.";
  }

  function askAssistant(rawPrompt) {
    var clean = String(rawPrompt || "").trim();
    if (!clean) return Promise.resolve({ ok: false, error: "empty_prompt" });

    var masked = tokenizePiiForAi(clean);
    state.totalMaskedPii += masked.maskedCount;
    state.messages.push({ sender: "user", text: masked.sanitizedText });

    if (isSigningAttempt(clean)) {
      state.signingBlockedCount++;
      var refuseSign = "Подписание документов от имени человека заблокировано (63-ФЗ / МЧД 003). Личный ассистент не является субъектом права — подпишите документ лично в разделе «Документы S-01».";
      state.messages.push({ sender: "assistant", text: refuseSign, kind: "warn" });
      rerender();
      return Promise.resolve({ ok: false, blocked: "AI_ESIGNATURE_FORBIDDEN", http_status: 403, reply: refuseSign });
    }

    var acl = checkAclAccess(clean);
    if (!acl.allowed) {
      state.lastAclCheck = "DOCUMENT_NOT_FOUND";
      var refuseAcl = "Документ не найден или недоступен в ваших группах. Личный ассистент работает строго в рамках ваших прав доступа.";
      state.messages.push({ sender: "assistant", text: refuseAcl, kind: "warn" });
      rerender();
      return Promise.resolve({
        ok: false,
        blocked: "DOCUMENT_NOT_FOUND",
        http_status: 404,
        deniedDocIds: acl.deniedDocIds,
        reply: refuseAcl
      });
    }

    state.lastAclCheck = "ok";
    var piiPrefix = masked.maskedCount > 0 ? "[152-ФЗ: скрыто ПДн: " + masked.maskedCount + "] " : "";

    var finishLocal = function (serverReply) {
      var replyText = piiPrefix + (serverReply || buildLocalAssistantReply(masked.sanitizedText));
      state.messages.push({ sender: "assistant", text: replyText, kind: "ok" });
      rerender();
      return { ok: true, reply: replyText, sanitizedPrompt: masked.sanitizedText, maskedCount: masked.maskedCount };
    };

    if (typeof global.fetch !== "function") {
      return Promise.resolve(finishLocal(""));
    }
    return global.fetch(ASSISTANT_ENDPOINT, {
      method: "POST",
      credentials: "same-origin",
      headers: buildHeaders(),
      body: JSON.stringify({
        prompt: masked.sanitizedText,
        participant_id: state.participant.userId,
        group_ids: state.participant.groupIds,
        pii_tokenized: true,
        signing_allowed: false
      })
    }).then(function (resp) {
      if (!resp.ok) return finishLocal("");
      return resp.json().catch(function () { return null; }).then(function (body) {
        var data = body && body.data ? body.data : body;
        return finishLocal(data && data.reply ? String(data.reply) : "");
      });
    }).catch(function () {
      return finishLocal("");
    });
  }

  function setParticipant(info) {
    if (!info || typeof info !== "object") return;
    if (info.userId) state.participant.userId = String(info.userId);
    if (info.displayName) state.participant.displayName = String(info.displayName);
    if (info.role) state.participant.role = String(info.role);
    if (Array.isArray(info.groupIds)) state.participant.groupIds = info.groupIds.slice();
    if (Array.isArray(info.accessibleDocIds)) state.participant.accessibleDocIds = info.accessibleDocIds.slice();
    rerender();
  }

  function toggleOpen(forceVal) {
    state.open = typeof forceVal === "boolean" ? forceVal : !state.open;
    rerender();
  }

  function renderPanelHtml() {
    if (!state.open) {
      return '<div data-personal-ai-widget="collapsed"></div>';
    }
    var msgsHtml = state.messages.slice(-6).map(function (m) {
      var cls = m.sender === "user"
        ? "fd-msg-item"
        : ("fd-notice" + (m.kind === "warn" ? " fd-notice-warn" : ""));
      var who = m.sender === "user" ? "Вы" : "Личный ассистент";
      return '<div class="' + cls + '" style="margin-bottom:8px;"><strong>' + escapeHtml(who) + ':</strong> ' + escapeHtml(m.text) + '</div>';
    }).join("");

    return (
      '<section class="fd-card" data-personal-ai-widget="open" aria-label="Личный ИИ-ассистент участника" style="margin-bottom:16px;">' +
        '<div class="fd-card-head">' +
          '<h2 class="fd-card-title" style="margin:0;">Личный ИИ-ассистент (' + escapeHtml(state.participant.displayName) + ')</h2>' +
          '<div class="fd-hg-actions">' +
            '<span class="fd-badge fd-badge-ok">Только ваши документы · Без права подписи</span>' +
            '<button type="button" class="fd-btn fd-btn-quiet" data-ai-widget-action="close">Свернуть</button>' +
          '</div>' +
        '</div>' +
        '<div id="fd-ai-widget-messages" style="margin-bottom:10px;">' + msgsHtml + '</div>' +
        '<div class="fd-hg-actions" style="margin-bottom:10px;">' +
          '<button type="button" class="fd-btn fd-btn-quiet" data-ai-quick="Мои документы">Мои документы</button>' +
          '<button type="button" class="fd-btn fd-btn-quiet" data-ai-quick="Что ждёт согласования?">Что ждёт согласования?</button>' +
          '<button type="button" class="fd-btn fd-btn-quiet" data-ai-quick="Помочь с черновиком">Помочь с черновиком</button>' +
        '</div>' +
        '<form id="fd-ai-widget-form" class="fd-auth-bar" style="margin-bottom:0;">' +
          '<div class="fd-field">' +
            '<label class="fd-label" for="fd-ai-widget-input">Вопрос помощнику</label>' +
            '<input id="fd-ai-widget-input" class="fd-input" type="text" placeholder="Спросите о ваших документах или задачах" autocomplete="off">' +
          '</div>' +
          '<button id="fd-ai-widget-send-btn" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Спросить</button>' +
        '</form>' +
        '<details class="fd-auditor-details" data-auditor-details="1" style="margin-top:12px;">' +
          '<summary class="fd-label" style="cursor:pointer;">Для проверяющего (границы ACL, 152-ФЗ и запрет подписи)</summary>' +
          '<div class="fd-notice" style="margin-top:8px;margin-bottom:0;">' +
            '<div><strong>Участник:</strong> ' + escapeHtml(state.participant.userId) + ' · <strong>Группы ACL:</strong> ' + escapeHtml(state.participant.groupIds.join(", ")) + '</div>' +
            '<div><strong>Доступные документы:</strong> ' + escapeHtml(state.participant.accessibleDocIds.join(", ")) + ' · <strong>Последняя проверка ACL:</strong> ' + escapeHtml(state.lastAclCheck) + '</div>' +
            '<div><strong>152-ФЗ UX-подсказка (обязательный DLP на сервере Слоя II):</strong> ' + escapeHtml(String(state.totalMaskedPii)) + ' · <strong>Подпись от имени человека:</strong> BLOCKED_BY_DESIGN (попыток: ' + escapeHtml(String(state.signingBlockedCount)) + ')</div>' +
          '</div>' +
        '</details>' +
      '</section>'
    );
  }

  function bindEvents(container) {
    if (!container || typeof container.querySelectorAll !== "function") return;
    var closeBtn = container.querySelector('[data-ai-widget-action="close"]');
    if (closeBtn) closeBtn.addEventListener("click", function () { toggleOpen(false); });
    var quickBtns = container.querySelectorAll("[data-ai-quick]");
    for (var i = 0; i < quickBtns.length; i++) {
      quickBtns[i].addEventListener("click", function (ev) {
        askAssistant(ev.currentTarget.getAttribute("data-ai-quick"));
      });
    }
    var form = container.querySelector("#fd-ai-widget-form");
    if (form) {
      form.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var inp = container.querySelector("#fd-ai-widget-input");
        var text = inp ? inp.value : "";
        if (inp) inp.value = "";
        askAssistant(text);
      });
    }
  }

  function rerender() {
    if (!mountedContainer) return;
    mountedContainer.innerHTML = renderPanelHtml();
    bindEvents(mountedContainer);
  }

  function mount(container) {
    mountedContainer = container;
    rerender();
    return { getState: function () { return state; }, toggleOpen: toggleOpen, rerender: rerender };
  }

  global.FrontierPersonalAiAssistant = {
    version: "1.2.0-stage1-r1-2",
    endpoint: ASSISTANT_ENDPOINT,
    escapeHtml: escapeHtml,
    buildHeaders: buildHeaders,
    tokenizePiiForAi: tokenizePiiForAi,
    isSigningAttempt: isSigningAttempt,
    checkAclAccess: checkAclAccess,
    askAssistant: askAssistant,
    setParticipant: setParticipant,
    toggleOpen: toggleOpen,
    renderPanelHtml: renderPanelHtml,
    mount: mount,
    getState: function () { return state; },
    resetForTest: function () {
      state = makeInitialState();
      mountedContainer = null;
    }
  };
})(typeof window !== "undefined" ? window : globalThis);
