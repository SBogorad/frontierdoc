/* FrontierDoc v0.1.0 — компактная панель «Написать / Входящие».
 * Clean-Room MIT | 0 внешних зависимостей | Calm UI: 3 buttons max.
 * Контракт: docs/task 894 (Hermes), API /api/messages/*.
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    var api = factory();
    root.FrontierMessagingPanel = api;
    // defer-скрипт исполняется до DOMContentLoaded: монтируем панель только
    // после готовности DOM, иначе #app ещё пуст (урок s01_context_bridge, Orca №757).
    if (typeof document !== "undefined" && document && document.addEventListener) {
      var boot = function () {
        try {
          api.mount(document, { mountPoint: document.body || document.documentElement });
        } catch (e) {
          if (typeof console !== "undefined" && console.warn) {
            console.warn("FrontierMessagingPanel: auto-mount skipped: " + e.message);
          }
        }
      };
      if (document.readyState === "loading") {
        document.addEventListener("DOMContentLoaded", boot, { once: true });
      } else {
        boot();
      }
    }
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  var DEFAULT_BASE = "";
  var POLL_MS = 5000;
  // Calm UI: ≤5 действий на экран = 1 «Отправить» + до 4 «Ответить».
  var MAX_INBOX = 4;

  function buildSendPayload(from, to, subject, body) {
    return {
      from: String(from || ""),
      to: String(to || ""),
      subject: String(subject || ""),
      body: String(body || ""),
      attachments: []
    };
  }

  function url(base, path) {
    return String(base || DEFAULT_BASE).replace(/\/$/, "") + String(path);
  }

  function sendMessage(opts) {
    var o = opts || {};
    var fetchImpl = o.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (typeof fetchImpl !== "function") return Promise.reject(new Error("FETCH_UNAVAILABLE"));
    var payload = buildSendPayload(o.from, o.to, o.subject, o.body);
    if (!payload.from || !payload.to) return Promise.reject(new Error("FROM_TO_REQUIRED"));
    return Promise.resolve(fetchImpl(url(o.baseUrl, "/api/messages/send"), {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-participant": payload.from
      },
      body: JSON.stringify(payload)
    })).then(function (res) {
      if (!res || res.status !== 201) throw new Error("SEND_STATUS_" + (res && res.status));
      return res.json ? res.json() : null;
    });
  }

  function fetchInbox(opts) {
    var o = opts || {};
    var fetchImpl = o.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (typeof fetchImpl !== "function") return Promise.reject(new Error("FETCH_UNAVAILABLE"));
    var qs = "participant=" + encodeURIComponent(String(o.participant || "")) +
      "&direction=" + encodeURIComponent(String(o.direction || "in")) +
      "&since=" + encodeURIComponent(String(o.since || ""));
    return Promise.resolve(fetchImpl(url(o.baseUrl, "/api/messages/inbox?" + qs), {
      method: "GET",
      headers: { Accept: "application/json" }
    })).then(function (res) {
      if (!res || res.status !== 200) throw new Error("INBOX_STATUS_" + (res && res.status));
      return res.json ? res.json() : { messages: [] };
    });
  }

  function ackMessage(opts) {
    var o = opts || {};
    var fetchImpl = o.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (typeof fetchImpl !== "function") return Promise.reject(new Error("FETCH_UNAVAILABLE"));
    var payload = {
      actor: String(o.actor || ""),
      status: String(o.status || "replied"),
      reply: String(o.reply || "")
    };
    return Promise.resolve(fetchImpl(url(o.baseUrl, "/api/messages/" + encodeURIComponent(String(o.id || "")) + "/ack"), {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "x-participant": payload.actor
      },
      body: JSON.stringify(payload)
    })).then(function (res) {
      if (!res || res.status !== 200) throw new Error("ACK_STATUS_" + (res && res.status));
      return res.json ? res.json() : null;
    });
  }

  function nextCursor(payload, messages) {
    if (payload && payload.cursor) return String(payload.cursor);
    var list = Array.isArray(messages) ? messages : [];
    var last = list[list.length - 1];
    return String((last && (last.id || last.cursor)) || (payload && payload.since) || "");
  }

  function resolveParticipant(doc, options) {
    var o = options || {};
    if (o.participant) return String(o.participant);
    var de = doc && doc.documentElement;
    if (de && de.dataset && de.dataset.participant) return String(de.dataset.participant);
    try {
      if (typeof localStorage !== "undefined" && localStorage && localStorage.getItem) {
        var v = localStorage.getItem("frontierdoc_participant");
        if (v) return String(v);
      }
    } catch (_e) {}
    return "operator";
  }

  function el(doc, tag, cls, text) {
    var node = doc.createElement(tag);
    if (cls) node.className = cls;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function mount(doc, options) {
    var o = options || {};
    var d = doc || (typeof document !== "undefined" ? document : null);
    if (!d) throw new Error("DOCUMENT_UNAVAILABLE");
    if (d.querySelector && d.querySelector("[data-messaging-panel]")) {
      return { destroy: function () {} };
    }
    var participant = resolveParticipant(d, o);
    var baseUrl = o.baseUrl || DEFAULT_BASE;
    var fetchImpl = o.fetchImpl || (typeof fetch === "function" ? fetch : null);
    if (typeof fetchImpl !== "function" && !o.testMode) throw new Error("FETCH_UNAVAILABLE");

    var host = el(d, "section", "fd-messaging-panel calm-hide-secondary");
    host.setAttribute("data-messaging-panel", "1");
    host.setAttribute("data-participant", participant);
    var title = el(d, "h3", "", "Написать / Входящие");
    host.appendChild(title);

    var form = el(d, "form", "fd-messaging-form");
    var inputTo = el(d, "input", "fd-msg-to");
    inputTo.type = "text"; inputTo.placeholder = "Кому"; inputTo.setAttribute("aria-label", "Кому");
    var inputSubject = el(d, "input", "fd-msg-subject");
    inputSubject.type = "text"; inputSubject.placeholder = "Тема"; inputSubject.setAttribute("aria-label", "Тема");
    var inputBody = el(d, "textarea", "fd-msg-body");
    inputBody.placeholder = "Текст"; inputBody.setAttribute("aria-label", "Текст");
    var sendBtn = el(d, "button", "fd-msg-send calm-hide-secondary", "Отправить");
    sendBtn.type = "submit";
    form.appendChild(inputTo); form.appendChild(inputSubject); form.appendChild(inputBody); form.appendChild(sendBtn);
    host.appendChild(form);

    var list = el(d, "ul", "fd-msg-inbox");
    host.appendChild(list);
    var status = el(d, "div", "fd-msg-status", "");
    host.appendChild(status);

    var mountPoint = o.mountPoint || d.getElementById("fd-messaging-host") || d.getElementById("app") || d.body;
    if (mountPoint && mountPoint.appendChild) mountPoint.appendChild(host);

    var cursor = "";
    var timer = null;
    var destroyed = false;

    function render(messages) {
      while (list.firstChild) list.removeChild(list.firstChild);
      var arr = Array.isArray(messages) ? messages : [];
      arr.slice(0, MAX_INBOX).forEach(function (m) {
        var li = el(d, "li", "fd-msg-item");
        li.appendChild(el(d, "span", "fd-msg-from", m.from || ""));
        li.appendChild(el(d, "span", "fd-msg-subject", m.subject || ""));
        var reply = el(d, "button", "fd-msg-reply calm-hide-secondary", "Ответить");
        reply.type = "button";
        reply.addEventListener("click", function () {
          ackMessage({ fetchImpl: fetchImpl, baseUrl: baseUrl, id: m.id, actor: participant, status: "replied", reply: "Принято" })
            .then(function () { status.textContent = "Ответ отправлен"; })
            .catch(function (e) { status.textContent = "Ошибка ответа: " + e.message; });
        });
        li.appendChild(reply);
        list.appendChild(li);
      });
    }

    function poll() {
      if (destroyed) return;
      fetchInbox({ fetchImpl: fetchImpl, baseUrl: baseUrl, participant: participant, direction: "in", since: cursor })
        .then(function (payload) {
          if (destroyed) return;
          var msgs = payload && Array.isArray(payload.messages) ? payload.messages : [];
          render(msgs);
          cursor = nextCursor(payload, msgs);
          status.textContent = "Входящих: " + msgs.length + (msgs.length > MAX_INBOX ? " (показаны первые " + MAX_INBOX + ")" : "");
        })
        .catch(function (e) { if (!destroyed) status.textContent = "Ошибка inbox: " + e.message; });
    }

    form.addEventListener("submit", function (ev) {
      if (ev && ev.preventDefault) ev.preventDefault();
      sendMessage({ fetchImpl: fetchImpl, baseUrl: baseUrl, from: participant, to: inputTo.value, subject: inputSubject.value, body: inputBody.value })
        .then(function () { status.textContent = "Отправлено"; inputSubject.value = ""; inputBody.value = ""; poll(); })
        .catch(function (e) { status.textContent = "Ошибка отправки: " + e.message; });
    });

    poll();
    if (o.autoPoll !== false) timer = setInterval(poll, POLL_MS);
    return {
      destroy: function () { destroyed = true; if (timer) clearInterval(timer); if (host.parentNode) host.parentNode.removeChild(host); },
      element: host,
      participant: participant
    };
  }

  return {
    buildSendPayload: buildSendPayload,
    sendMessage: sendMessage,
    fetchInbox: fetchInbox,
    ackMessage: ackMessage,
    nextCursor: nextCursor,
    resolveParticipant: resolveParticipant,
    mount: mount
  };
});
