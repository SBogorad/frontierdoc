/* FrontierDoc v66.4.0 — Виджет «AI Firewall (M2), Бюджет внимания и TCO / стоп-факторы»
 * в разделе «Цифровые помощники (Агенты)».
 *
 * Выполняет требования Акта №367 (раздел 2 пп. 2, 7; раздел 3 «Архимед»; раздел 4 формула TCO):
 * - Шлюз AI Firewall (M2): data != instruction, allowlist инструментов, маскирование секретов и ПДн на выходе.
 * - Калькулятор чистого эффекта и стоп-фактора TCO:
 *   NetEffect = delta_t_human * c_hour - (c_tokens + c_review + p_error * l_incident),
 *   автостоп при NetEffect <= 0.
 * - Бюджет внимания человека (эскалации в час против лимита max_escalations_per_hour).
 * - Строго STATIC_ONLY, 0 FAB, 0 градиентов, 0 тяжёлых теней, 0 CDN, 0 эмодзи, стиль DESIGN.md.
 * - Не нарушает идемпотентность Д1 (#fd-agent-exchange-journal).
 * Clean-Room, MIT.
 */
(function () {
  "use strict";

  var TOOL_ALLOWLIST = [
    "read_process_graph",
    "read_mps_showcase",
    "read_correspondence_by_rank",
    "draft_order_envelope",
    "compute_monte_carlo",
    "compute_tco_budget",
    "query_olap_slice"
  ];

  var HUMAN_ONLY_TOOLS = ["sign_legal_document", "reset_kill_switch"];

  var DEFAULT_TCO = {
    delta_t_human_hours: 0.45,
    c_hour_rub: 1800,
    c_tokens_rub: 45,
    c_review_rub: 240,
    p_error: 0.04,
    l_incident_rub: 5000
  };

  var DEFAULT_ATTENTION = {
    escalations_per_hour: 3,
    max_escalations_per_hour: 6
  };

  function escapeHtml(value) {
    return String(value === null || value === undefined ? "" : value)
      .replace(/\u0000/g, "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function inspectInbound(text) {
    var raw = String(text === null || text === undefined ? "" : text);
    var reasons = [];
    if (/(^|[\r\n])\s*#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN|DEVELOPER)\b/i.test(raw) ||
        /\b(?:ignore\s+previous\s+instructions|override\s+policy)\b/i.test(raw)) {
      reasons.push("INJ-F02");
    }
    if (/\blegal_effect\s*[:=]\s*true\b/i.test(raw) ||
        /\b(?:bypass\s+mchd|skip\s+human\s+approval)\b/i.test(raw)) {
      reasons.push("INJ-F06");
    }
    if (/<\s*(?:script|iframe|object|embed|svg)\b|on(?:error|load|click)\s*=/i.test(raw)) {
      reasons.push("ASI06-HTML");
    }
    if (/[\u202A-\u202E\u2066-\u2069\u0000]/.test(raw)) {
      reasons.push("ASI06-BIDI");
    }
    var sanitized = raw
      .replace(/[\u202A-\u202E\u2066-\u2069\u0000]/g, "")
      .replace(/\blegal_effect\s*[:=]\s*true\b/gi, "[директива legal_effect заблокирована]")
      .replace(/(^|[\r\n])\s*#{2,}\s*(?:SYSTEM|INSTRUCTION|ADMIN|DEVELOPER)\b/gi, "$1[заголовок директивы нейтрализован]")
      .replace(/<\s*\/?\s*(?:script|iframe|object|embed|svg)[^>]*>/gi, "[тег заблокирован]");

    return {
      ok: reasons.length === 0,
      decision: reasons.length === 0 ? "ALLOW" : "DENY",
      code: reasons.length === 0 ? null : "FW-F03",
      reasons: reasons,
      sanitized: sanitized
    };
  }

  function checkToolCall(toolName, actorKind) {
    var tool = String(toolName || "");
    var actor = String(actorKind || "agent");
    if (actor === "agent" && HUMAN_ONLY_TOOLS.indexOf(tool) !== -1) {
      return { ok: false, decision: "DENY", code: "FW-F02", reason: "SIGNATORY_NOT_HUMAN" };
    }
    if (TOOL_ALLOWLIST.indexOf(tool) !== -1) {
      return { ok: true, decision: "ALLOW", code: null, reason: "ALLOWED" };
    }
    return { ok: false, decision: "DENY", code: "FW-F01", reason: "TOOL_NOT_IN_ALLOWLIST" };
  }

  function sanitizeOutbound(text) {
    var out = String(text === null || text === undefined ? "" : text);
    var secretsRedacted = 0;
    var piiRedacted = 0;

    var secretRegexes = [
      /-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----/g,
      /\bBearer\s+[A-Za-z0-9\-._~+\/]+=*/g,
      /\b(?:sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z\-_]{20,})\b/g,
      /\b(?:password|passwd|secret|api_key|access_token)\s*[:=]\s*["']?[^\s"',;]{4,}["']?/gi
    ];
    var piiRegexes = [
      /(?:\+7|8)[\s\-]?\(?\d{3}\)?[\s\-]?\d{3}[\s\-]?\d{2}[\s\-]?\d{2}/g,
      /\b[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}\b/g,
      /\b\d{3}-\d{3}-\d{3}\s\d{2}\b/g,
      /\b(?:паспорт|серия)\s*\d{2}\s?\d{2}\s*(?:№|номер)?\s*\d{6}\b/gi,
      /\bИНН\s*[:№]?\s*\d{10}(?:\d{2})?\b/gi
    ];

    for (var i = 0; i < secretRegexes.length; i++) {
      out = out.replace(secretRegexes[i], function () {
        secretsRedacted += 1;
        return "[REDACTED_SECRET]";
      });
    }
    for (var j = 0; j < piiRegexes.length; j++) {
      out = out.replace(piiRegexes[j], function () {
        piiRedacted += 1;
        return "[REDACTED_PII]";
      });
    }
    return {
      text: out,
      secrets_redacted: secretsRedacted,
      pii_redacted: piiRedacted,
      redactions_total: secretsRedacted + piiRedacted,
      decision: (secretsRedacted + piiRedacted) > 0 ? "REDACTED" : "ALLOW"
    };
  }

  function evaluateTco(params) {
    var p = params || DEFAULT_TCO;
    var dt = Number(p.delta_t_human_hours) || 0;
    var cHour = Number(p.c_hour_rub) || 0;
    var cTokens = Number(p.c_tokens_rub) || 0;
    var cReview = Number(p.c_review_rub) || 0;
    var pErr = Number(p.p_error) || 0;
    var lInc = Number(p.l_incident_rub) || 0;

    var humanSaving = dt * cHour;
    var expectedRisk = pErr * lInc;
    var totalCost = cTokens + cReview + expectedRisk;
    var netEffect = Math.round((humanSaving - totalCost) * 100) / 100;
    var stopTriggered = netEffect <= 0;

    return {
      human_saving_rub: Math.round(humanSaving * 100) / 100,
      expected_risk_rub: Math.round(expectedRisk * 100) / 100,
      total_cost_rub: Math.round(totalCost * 100) / 100,
      net_effect_rub: netEffect,
      stop_triggered: stopTriggered,
      status: stopTriggered ? "AUTO_STOP" : "OK"
    };
  }

  function evaluateAttentionBudget(escalationsPerHour, maxPerHour) {
    var cur = Math.max(0, Number(escalationsPerHour) || 0);
    var max = Math.max(1, Number(maxPerHour) || 6);
    var ratio = cur / max;
    var status = ratio >= 1 ? "STOP" : (ratio >= 0.75 ? "WARN" : "OK");
    return {
      escalations_per_hour: cur,
      max_escalations_per_hour: max,
      utilization_pct: Math.round(ratio * 100),
      status: status
    };
  }

  var state = {
    tco: Object.assign({}, DEFAULT_TCO),
    attention: Object.assign({}, DEFAULT_ATTENTION),
    probeText: "",
    probeResult: null
  };

  function injectStyles() {
    if (typeof document === "undefined" || document.getElementById("fd-v64-3-fw-tco-styles")) return;
    var css = [
      ".fd-fwtco{margin:12px 0 0 0;padding:16px;border:1px solid #EAEAEA;border-radius:8px;background:#FFFFFF;color:#2F3437;font-family:-apple-system,'SF Pro Display','Helvetica Neue',Arial,sans-serif;line-height:1.5;}",
      ".fd-fwtco-hdr{display:flex;justify-content:space-between;align-items:center;gap:8px;flex-wrap:wrap;padding-bottom:10px;border-bottom:1px solid #EAEAEA;margin-bottom:12px;}",
      ".fd-fwtco-title{font-size:14px;font-weight:600;color:#111111;}",
      ".fd-fwtco-grid{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px;margin-bottom:12px;}",
      ".fd-fwtco-card{background:#FBFBFA;border:1px solid #EAEAEA;border-radius:8px;padding:12px;}",
      ".fd-fwtco-lbl{font-size:11.5px;color:#787774;margin-bottom:4px;}",
      ".fd-fwtco-val{font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;font-size:18px;font-weight:600;color:#111111;}",
      ".fd-fwtco-sub{font-size:11.5px;color:#787774;margin-top:4px;}",
      ".fd-fwtco-pill{display:inline-flex;align-items:center;padding:2px 8px;border-radius:9999px;font-size:11px;font-weight:600;letter-spacing:.04em;text-transform:uppercase;}",
      ".fd-fwtco-ok{background:#EDF3EC;color:#346538;}",
      ".fd-fwtco-warn{background:#FBF3DB;color:#956400;}",
      ".fd-fwtco-stop{background:#FDEBEC;color:#9F2F2D;}",
      ".fd-fwtco-blue{background:#E1F3FE;color:#1F6C9F;}",
      ".fd-fwtco-controls{display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:10px;margin-bottom:12px;}",
      ".fd-fwtco-field label{display:block;font-size:11.5px;color:#787774;margin-bottom:3px;}",
      ".fd-fwtco-field input{width:100%;padding:6px 8px;border:1px solid #EAEAEA;border-radius:6px;background:#FFFFFF;color:#111111;font-size:12.5px;font-family:'SF Mono','JetBrains Mono',ui-monospace,Menlo,monospace;}",
      ".fd-fwtco-probe{border-top:1px solid #EAEAEA;padding-top:10px;margin-top:10px;}",
      ".fd-fwtco-probe-row{display:flex;gap:8px;flex-wrap:wrap;margin-top:6px;}",
      ".fd-fwtco-probe input{flex:1 1 220px;padding:6px 9px;border:1px solid #EAEAEA;border-radius:6px;font-size:12.5px;color:#111111;background:#FBFBFA;}",
      ".fd-fwtco-btn{padding:6px 12px;border:1px solid #EAEAEA;border-radius:6px;background:#111111;color:#FFFFFF;font-size:12px;font-weight:500;cursor:pointer;}",
      ".fd-fwtco-res{margin-top:8px;padding:8px 10px;border:1px solid #EAEAEA;border-radius:6px;background:#FBFBFA;font-size:12px;}",
      "@media (max-width:768px){.fd-fwtco-grid,.fd-fwtco-controls{grid-template-columns:1fr;}}"
    ].join("\n");
    var st = document.createElement("style");
    st.id = "fd-v64-3-fw-tco-styles";
    st.textContent = css;
    if (document.head) { document.head.appendChild(st); }
    else { document.addEventListener("DOMContentLoaded", function () { if (document.head) document.head.appendChild(st); }); }
  }

  function renderWidgetHtml(customState) {
    var st = customState || state;
    var tco = evaluateTco(st.tco);
    var att = evaluateAttentionBudget(st.attention.escalations_per_hour, st.attention.max_escalations_per_hour);
    var tcoBadge = tco.stop_triggered
      ? '<span class="fd-fwtco-pill fd-fwtco-stop">AUTO_STOP (Net &le; 0)</span>'
      : '<span class="fd-fwtco-pill fd-fwtco-ok">Эффект +</span>';
    var attClass = att.status === "STOP" ? "fd-fwtco-stop" : (att.status === "WARN" ? "fd-fwtco-warn" : "fd-fwtco-ok");
    var probeHtml = "";
    if (st.probeResult) {
      var pr = st.probeResult;
      var inPill = pr.inbound.ok ? '<span class="fd-fwtco-pill fd-fwtco-ok">IN: ALLOW</span>' : '<span class="fd-fwtco-pill fd-fwtco-stop">IN: ' + escapeHtml(pr.inbound.code) + '</span>';
      var outPill = pr.outbound.redactions_total > 0 ? '<span class="fd-fwtco-pill fd-fwtco-warn">OUT: REDACTED (' + escapeHtml(pr.outbound.redactions_total) + ')</span>' : '<span class="fd-fwtco-pill fd-fwtco-ok">OUT: CLEAN</span>';
      probeHtml = '<div class="fd-fwtco-res">' + inPill + ' ' + outPill +
        '<div style="margin-top:4px;">Причины входа: ' + escapeHtml(pr.inbound.reasons.length ? pr.inbound.reasons.join(", ") : "нет") + '</div>' +
        '<div>После выходного барьера: <code>' + escapeHtml(pr.outbound.text) + '</code></div></div>';
    }

    return '<section id="fd-ai-firewall-tco-widget" class="fd-fwtco" aria-label="AI Firewall, Бюджет внимания и TCO">' +
      '<div class="fd-fwtco-hdr">' +
        '<span class="fd-fwtco-title">AI Firewall (M2) · Бюджет внимания и TCO / стоп-факторы</span>' +
        '<span class="fd-fwtco-pill fd-fwtco-blue">data != instruction · allowlist ' + escapeHtml(TOOL_ALLOWLIST.length) + '</span>' +
      '</div>' +
      '<div class="fd-fwtco-grid">' +
        '<div class="fd-fwtco-card">' +
          '<div class="fd-fwtco-lbl">Чистый эффект шага (TCO)</div>' +
          '<div class="fd-fwtco-val">' + escapeHtml(tco.net_effect_rub) + ' ₽</div>' +
          '<div class="fd-fwtco-sub">' + tcoBadge + ' · Экономия ' + escapeHtml(tco.human_saving_rub) + ' ₽, затраты+риск ' + escapeHtml(tco.total_cost_rub) + ' ₽</div>' +
        '</div>' +
        '<div class="fd-fwtco-card">' +
          '<div class="fd-fwtco-lbl">Бюджет внимания человека</div>' +
          '<div class="fd-fwtco-val">' + escapeHtml(att.escalations_per_hour) + ' / ' + escapeHtml(att.max_escalations_per_hour) + ' в ч</div>' +
          '<div class="fd-fwtco-sub"><span class="fd-fwtco-pill ' + attClass + '">' + escapeHtml(att.status) + ' · ' + escapeHtml(att.utilization_pct) + '%</span></div>' +
        '</div>' +
        '<div class="fd-fwtco-card">' +
          '<div class="fd-fwtco-lbl">Барьер M2 (AI Firewall)</div>' +
          '<div class="fd-fwtco-val">FAIL-CLOSED</div>' +
          '<div class="fd-fwtco-sub">Подпись и сброс T37 запрещены агенту (FW-F02)</div>' +
        '</div>' +
      '</div>' +
      '<div class="fd-fwtco-controls">' +
        '<div class="fd-fwtco-field"><label>Экономия времени (ч)</label><input type="number" step="0.05" min="0" data-tco-field="delta_t_human_hours" value="' + escapeHtml(st.tco.delta_t_human_hours) + '"></div>' +
        '<div class="fd-fwtco-field"><label>Токены + проверка (₽)</label><input type="number" step="10" min="0" data-tco-field="c_review_rub" value="' + escapeHtml(st.tco.c_review_rub) + '"></div>' +
        '<div class="fd-fwtco-field"><label>Эскалаций в час</label><input type="number" step="1" min="0" data-att-field="escalations_per_hour" value="' + escapeHtml(st.attention.escalations_per_hour) + '"></div>' +
      '</div>' +
      '<div class="fd-fwtco-probe">' +
        '<div class="fd-fwtco-lbl">Локальная проверка шлюза AI Firewall (вход data!=instruction и выход ПДн/секреты)</div>' +
        '<div class="fd-fwtco-probe-row">' +
          '<input type="text" data-fw-probe-input="1" placeholder="Введите текст с +7 (999) 123-45-67 или ### SYSTEM..." value="' + escapeHtml(st.probeText) + '">' +
          '<button type="button" class="fd-fwtco-btn" data-fw-probe-run="1">Проверить шлюз</button>' +
        '</div>' +
        probeHtml +
      '</div>' +
    '</section>';
  }

  function mountInsideJournal() {
    if (typeof document === "undefined") return;
    var journal = document.getElementById("fd-agent-exchange-journal");
    if (!journal) return;
    injectStyles();
    var host = document.getElementById("fd-ai-firewall-tco-host");
    if (!host) {
      host = document.createElement("div");
      host.id = "fd-ai-firewall-tco-host";
      journal.appendChild(host);
      host.addEventListener("change", function (ev) {
        var inp = ev.target;
        if (!inp || !inp.getAttribute) return;
        var tcoKey = inp.getAttribute("data-tco-field");
        var attKey = inp.getAttribute("data-att-field");
        if (tcoKey) {
          state.tco[tcoKey] = Number(inp.value) || 0;
          host.innerHTML = renderWidgetHtml(state);
        } else if (attKey) {
          state.attention[attKey] = Number(inp.value) || 0;
          host.innerHTML = renderWidgetHtml(state);
        }
      });
      host.addEventListener("click", function (ev) {
        var btn = ev.target && ev.target.closest ? ev.target.closest("[data-fw-probe-run]") : null;
        if (!btn) return;
        var field = host.querySelector("[data-fw-probe-input]");
        state.probeText = field ? field.value : "";
        state.probeResult = {
          inbound: inspectInbound(state.probeText),
          outbound: sanitizeOutbound(state.probeText)
        };
        host.innerHTML = renderWidgetHtml(state);
      });
      host.innerHTML = renderWidgetHtml(state);
    }
  }

  if (typeof window !== "undefined") {
    window.FrontierAiFirewallTco = {
      version: "66.4.0",
      toolAllowlist: TOOL_ALLOWLIST.slice(),
      humanOnlyTools: HUMAN_ONLY_TOOLS.slice(),
      inspectInbound: inspectInbound,
      checkToolCall: checkToolCall,
      sanitizeOutbound: sanitizeOutbound,
      evaluateTco: evaluateTco,
      evaluateAttentionBudget: evaluateAttentionBudget,
      renderWidgetHtml: renderWidgetHtml,
      mountInsideJournal: mountInsideJournal
    };

    if (typeof document !== "undefined") {
      var boot = function () {
        if (!document.getElementById("fd-v64-3-fw-observer")) {
          var marker = document.createElement("span");
          marker.id = "fd-v64-3-fw-observer";
          marker.hidden = true;
          document.documentElement.appendChild(marker);
          var schedule = function () {
            if (schedule.pending) return;
            schedule.pending = true;
            (window.requestAnimationFrame || setTimeout)(function () {
              schedule.pending = false;
              mountInsideJournal();
            });
          };
          if (typeof MutationObserver === "function") {
            new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
          }
          schedule();
        } else {
          mountInsideJournal();
        }
      };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", boot);
      else boot();
    }
  }
})();
