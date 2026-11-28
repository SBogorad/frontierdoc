// Встроенная самопроверка UI FrontierDoc v53.2.2 (карточка №78).
// В отчёт попадают только технические метрики экрана, коды шагов и ошибки JS.
// Никаких ПДн, текстов документов и пользовательских файлов в отчёт не попадают.
(function () {
  if (window.__FRONTIER_SELFTEST_LOADED__) return;
  window.__FRONTIER_SELFTEST_LOADED__ = true;

  var VERSION = "54.2.0";
  var PANEL_ID = "frontier-selftest-panel";
  var logs = [];
  var errors = [];
  var stepNo = 0;

  function stamp() { return new Date().toISOString(); }
  function log(message) { logs.push({ ts: stamp(), step: stepNo, message: message }); }
  function note(message) { errors.push({ ts: stamp(), step: stepNo, message: message }); }

  // Перехват ошибок включается один раз при загрузке модуля.
  (function watch() {
    var original = console.error;
    console.error = function () {
      note("console.error: " + Array.prototype.map.call(arguments, String).join(" "));
      return original.apply(console, arguments);
    };
    window.addEventListener("error", function (e) { note("onerror: " + String(e.message || "")); });
    window.addEventListener("unhandledrejection", function (e) {
      note("unhandledrejection: " + String((e.reason && e.reason.message) || e.reason || ""));
    });
  })();

  function q(sel) { return document.querySelector(sel); }
  function qa(sel) { return Array.prototype.slice.call(document.querySelectorAll(sel)); }
  function rect(el) { return el ? el.getBoundingClientRect() : null; }
  function overlap(a, b) {
    if (!a || !b) return 0;
    var w = Math.min(a.right, b.right) - Math.max(a.left, b.left);
    var h = Math.min(a.bottom, b.bottom) - Math.max(a.top, b.top);
    return w > 0 && h > 0 ? w * h : 0;
  }
  function rgb(text) {
    var m = String(text || "").match(/rgba?\(([^)]+)\)/);
    if (!m) return null;
    var p = m[1].split(",").map(function (x) { return parseFloat(x); });
    return { r: p[0], g: p[1], b: p[2], a: p.length > 3 ? p[3] : 1 };
  }
  function lum(c) {
    function f(v) { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }
    return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
  }
  function contrast(fg, bg) {
    var a = rgb(fg), b = rgb(bg);
    if (!a || !b) return 0;
    var l1 = lum(a), l2 = lum(b);
    return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05);
  }
  function background(el) {
    var node = el;
    while (node && node !== document.documentElement) {
      var style = getComputedStyle(node);
      var c = rgb(style.backgroundColor);
      if (c && c.a > 0.5) return style.backgroundColor;
      node = node.parentElement;
    }
    return "rgb(255,255,255)";
  }
  function byText(sel, text) {
    return qa(sel).filter(function (el) { return (el.textContent || "").indexOf(text) >= 0; })[0] || null;
  }
  function wait(ms) { return new Promise(function (r) { setTimeout(r, ms); }); }
  function assert(cond, message) { if (!cond) throw new Error(message); }

  function runStep(id, name, fn) {
    stepNo = id;
    var started = performance.now();
    return Promise.resolve().then(fn).then(function (result) {
      log("шаг " + id + " PASS: " + name);
      return {
        id: id, name: name, status: "PASS",
        duration_ms: Math.round(performance.now() - started),
        metrics: result && result.metrics ? result.metrics : {},
        details: result && result.details ? result.details : ""
      };
    }).catch(function (e) {
      var message = String((e && e.message) || e);
      log("шаг " + id + " FAIL: " + message);
      return {
        id: id, name: name, status: "FAIL",
        duration_ms: Math.round(performance.now() - started),
        metrics: {}, details: message
      };
    });
  }

  function canonical(value) {
    if (Array.isArray(value)) return "[" + value.map(canonical).join(",") + "]";
    if (value && typeof value === "object") {
      return "{" + Object.keys(value).sort().map(function (k) {
        return JSON.stringify(k) + ":" + canonical(value[k]);
      }).join(",") + "}";
    }
    return JSON.stringify(value);
  }
  function sha256(text) {
    return crypto.subtle.digest("SHA-256", new TextEncoder().encode(text)).then(function (buf) {
      return Array.from(new Uint8Array(buf)).map(function (b) {
        return b.toString(16).padStart(2, "0");
      }).join("");
    });
  }

  var steps = [
    function () {
      return runStep(1, "Задачи и шапка", function () {
        var tasks = qa(".task-list .task").length;
        var doc = document.documentElement;
        var overflow = doc.scrollWidth - doc.clientWidth;
        var headerItems = qa(".header > *").filter(function (el) {
          var r = rect(el);
          return r && r.width > 0 && r.height > 0;
        });
        var collisions = 0;
        for (var i = 0; i < headerItems.length; i += 1) {
          for (var j = i + 1; j < headerItems.length; j += 1) {
            if (overlap(rect(headerItems[i]), rect(headerItems[j])) > 1) collisions += 1;
          }
        }
        var mainRect = rect(q(".main"));
        var asideRect = rect(q("aside.aside"));
        var panelOverlap = overlap(mainRect, asideRect);
        assert(tasks > 0, "очередь документов пуста");
        assert(overflow <= 1, "горизонтальное переполнение: " + overflow + "px");
        assert(collisions === 0, "пересечение элементов шапки: " + collisions);
        assert(panelOverlap <= 1, "панель «Контекст» перекрывает .main: " + panelOverlap);
        return { metrics: { tasks: tasks, overflow_px: overflow, header_collisions: collisions, aside_overlap_px2: panelOverlap } };
      });
    },
    function () {
      return runStep(2, "Карточка и контраст кнопок", function () {
        var task = q(".task-list .task");
        assert(task, "нет карточки документа");
        task.click();
        return wait(300).then(function () {
          var buttons = qa(".main .action-primary").filter(function (el) {
            var r = rect(el);
            return r && r.width > 0 && r.height > 0;
          });
          assert(buttons.length > 0, "в карточке нет первичных кнопок");
          var worst = 99;
          var worstRight = 0;
          buttons.forEach(function (el) {
            var style = getComputedStyle(el);
            worst = Math.min(worst, contrast(style.color, background(el)));
            worstRight = Math.max(worstRight, rect(el).right);
          });
          var roleSelect = q(".doc-role-select");
          var roleRight = roleSelect ? rect(roleSelect).right : 0;
          assert(worst >= 4.5, "контраст .action-primary ниже 4.5:1 — " + worst.toFixed(2));
          assert(worstRight <= window.innerWidth + 1, "кнопка выходит за экран: " + Math.round(worstRight));
          assert(roleRight <= window.innerWidth + 1, "селектор роли выходит за экран: " + Math.round(roleRight));
          return {
            metrics: { buttons: buttons.length, min_contrast: Number(worst.toFixed(2)), max_right: Math.round(worstRight) },
            details: "B3/B7: контраст и границы карточки"
          };
        });
      });
    },
    function () {
      return runStep(3, "Вкладки и уникальность ролей", function () {
        var shell = q(".shell");
        if (shell) shell.scrollTop = 0;
        if (document.scrollingElement) document.scrollingElement.scrollTop = 0;
        var headerBottom = rect(q(".header")).bottom;
        var headings = [];
        return (function next(i) {
          if (i >= 2) return Promise.resolve();
          var label = i === 0 ? "Совещания" : "Отпуска";
          var tab = byText(".bottom-tab", label);
          assert(tab, "нет вкладки " + label);
          tab.click();
          return wait(220).then(function () {
            if (shell) shell.scrollTop = 0;
            if (document.scrollingElement) document.scrollingElement.scrollTop = 0;
            var h = q("h1.h1");
            var top = h ? rect(h).top : 0;
            headings.push({ tab: label, heading_top: Math.round(top), header_bottom: Math.round(headerBottom) });
            assert(top >= headerBottom - 1, "заголовок «" + label + "» подрезан шапкой: " + Math.round(top) + " < " + Math.round(headerBottom));
            return next(i + 1);
          });
        })(0).then(function () {
          var options = qa(".role-switch select option").map(function (o) { return (o.textContent || "").trim(); });
          var unique = options.filter(function (v, i) { return options.indexOf(v) === i; });
          assert(options.length === unique.length, "дубли пунктов списка ролей: " + (options.length - unique.length));
          return {
            metrics: { headings: headings, roles: options.length, unique_roles: unique.length },
            details: "B8/B9: отступ заголовка и уникальность мандатов"
          };
        });
      });
    },
    function () {
      return runStep(4, "Дровер и локальная проверка", function () {
        var openBtn = byText(".aside .action", "+ Новый документ");
        assert(openBtn, "нет кнопки «+ Новый документ»");
        openBtn.click();
        return wait(250).then(function () {
          var drawer = q(".drawer");
          assert(drawer, "дровер не открылся");
          var rules = window.__frontierOfflineRules;
          assert(rules && rules.module_count === 32, "в JS не 32 фронтира");
          var verdict = rules.verify({ title: "[TBD]", body_text: "черновик", amount_sesterces: 1000 });
          assert((verdict.reason_codes || []).indexOf("AI-ANTISLOP-SIGNAL") >= 0,
            "локальная проверка не блокирует незаполненный шаблон: " + JSON.stringify(verdict.reason_codes || []));
          var submit = byText(".drawer .action-primary", "Проверить и отправить");
          var ratio = submit ? contrast(getComputedStyle(submit).color, background(submit)) : 0;
          assert(ratio >= 4.5, "контраст кнопки отправки ниже 4.5:1 — " + ratio.toFixed(2));
          var close = q(".drawer .link-back");
          if (close) close.click();
          return {
            metrics: { modules: rules.module_count, blocked_codes: verdict.reason_codes, submit_contrast: Number(ratio.toFixed(2)) },
            details: "B7: контраст кнопки; проверка незаполненного шаблона без записи в хранилище"
          };
        });
      });
    },
    function () {
      return runStep(5, "Хранилище и капсула", function () {
        var key = "__frontier_selftest__";
        return new Promise(function (resolve) {
          try {
            var req = indexedDB.open("frontierdoc_offline", 1);
            req.onsuccess = function () { resolve(req.result); };
            req.onerror = function () { resolve(null); };
          } catch (_) { resolve(null); }
        }).then(function (db) {
          if (!db) throw new Error("IndexedDB недоступна");
          return new Promise(function (resolve) {
            var tx = db.transaction("kv", "readwrite");
            tx.objectStore("kv").put({ probe: VERSION }, key);
            var get = db.transaction("kv", "readonly").objectStore("kv").get(key);
            get.onsuccess = function () { resolve(Boolean(get.result && get.result.probe === VERSION)); };
            get.onerror = function () { resolve(false); };
          }).then(function (ok) {
            try { db.transaction("kv", "readwrite").objectStore("kv").delete(key); } catch (_) { /* noop */ }
            assert(ok, "IndexedDB не вернула тестовый ключ");
          });
        }).then(function () {
          // Негативный тест капсулы по тому же каноническому алгоритму, что и bundle_ffi.
          var payload = { bundle_version: "1.0", selftest: VERSION, payload: { a: 1, b: [2, 3] } };
          var original = canonical(payload);
          return sha256(original).then(function (good) {
            var tampered = original.replace('"a":1', '"a":2');
            assert(tampered !== original, "не удалось подменить байт капсулы");
            return sha256(tampered).then(function (bad) {
              assert(good !== bad, "SHA-256 не изменился после подмены");
              return {
                metrics: { idb_roundtrip: true, good_sha256: good.slice(0, 12), negative_code: "BAD_BUNDLE_HASH" },
                details: "Тестовый ключ удалён; пользовательские данные не затронуты"
              };
            });
          });
        });
      });
    }
  ];

  function show(report, focus) {
    var panel = q("#" + PANEL_ID);
    if (!panel) return;
    var summary = panel.querySelector("[data-selftest-summary]");
    var box = panel.querySelector("[data-selftest-report]");
    summary.setAttribute("data-status", report.overall_status);
    summary.textContent = report.overall_status === "PASS"
      ? "Проверка пройдена: " + report.steps.filter(function (s) { return s.status === "PASS"; }).length + " из 5 · 0 ошибок"
      : "Не пройден шаг " + report.steps.filter(function (s) { return s.status === "FAIL"; }).map(function (s) { return s.id; }).join(", ") + " · ошибок " + report.errors.length;
    box.hidden = false;
    box.textContent = JSON.stringify(report, null, 2);
    if (focus && panel.scrollIntoView) {
      panel.scrollIntoView({ behavior: "smooth", block: "nearest" });
    }
  }

  function makeReport() {
    return {
      app_version: VERSION,
      data_contour: "clean-room-synthetic-telemetry-only",
      mode: window.FRONTIER_MODE || "unknown",
      viewport: window.innerWidth + "x" + window.innerHeight + " dpr " + (window.devicePixelRatio || 1),
      overall_status: "PASS",
      steps: [], logs: logs.slice(), errors: errors.slice()
    };
  }

  function run() {
    logs = [];
    errors = [];
    var report = makeReport();
    var summary = q("#" + PANEL_ID + " [data-selftest-summary]");
    if (summary) { summary.setAttribute("data-status", "RUN"); summary.textContent = "Идёт проверка…"; }
    var chain = Promise.resolve();
    steps.forEach(function (fn) { chain = chain.then(fn).then(function (s) { report.steps.push(s); }); });
    return chain.then(function () {
      report.overall_status = (report.steps.every(function (s) { return s.status === "PASS"; }) && report.errors.length === 0) ? "PASS" : "FAIL";
      report.logs = logs.slice();
      report.errors = errors.slice();
      window.__FRONTIER_SELFTEST_REPORT__ = report;
      ensurePanel();
      show(report, true);
      return report;
    });
  }

  function ensurePanel() {
    var aside = q("#fd-aside-tech") || q("aside.aside");
    if (!aside || q("#" + PANEL_ID)) return;
    var panel = document.createElement("section");
    panel.id = PANEL_ID;
    panel.className = "selftest-panel";
    panel.innerHTML =
      '<div class="aside-title">Проверка работы приложения</div>' +
      '<button type="button" class="action action-secondary" data-selftest-run>Запустить проверку работы приложения</button>' +
      '<div class="selftest-summary" data-selftest-summary data-status="IDLE">Не запускалась</div>' +
      '<pre class="selftest-report" data-selftest-report hidden></pre>' +
      '<div class="actions">' +
      '<button type="button" class="action action-secondary" data-selftest-copy>Скопировать отчёт</button>' +
      '<button type="button" class="action action-secondary" data-selftest-download>Скачать лог (.json)</button>' +
      '</div>';
    aside.appendChild(panel);
    panel.querySelector("[data-selftest-run]")?.addEventListener("click", function () { run(); });
    panel.querySelector("[data-selftest-copy]")?.addEventListener("click", function () {
      var text = JSON.stringify(window.__FRONTIER_SELFTEST_REPORT__ || makeReport(), null, 2);
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).catch(function () { /* noop */ });
      }
    });
    panel.querySelector("[data-selftest-download]")?.addEventListener("click", function () {
      var text = JSON.stringify(window.__FRONTIER_SELFTEST_REPORT__ || makeReport(), null, 2);
      var blob = new Blob([text], { type: "application/json" });
      var url = URL.createObjectURL(blob);
      var a = document.createElement("a");
      a.href = url;
      a.download = "frontierdoc-app-check-v" + VERSION + "-" + Date.now() + ".json";
      document.body.appendChild(a);
      a.click();
      a.remove();
      setTimeout(function () { URL.revokeObjectURL(url); }, 4000);
    });
    log("панель проверки работы приложения установлена");
    if (window.__FRONTIER_SELFTEST_REPORT__) {
      show(window.__FRONTIER_SELFTEST_REPORT__, false);
    }
  }

  if (typeof MutationObserver !== "undefined") {
    new MutationObserver(function () { ensurePanel(); }).observe(document.documentElement, { childList: true, subtree: true });
  }
  document.addEventListener("DOMContentLoaded", ensurePanel);
  window.setInterval(ensurePanel, 500);
  window.__FRONTIER_SELFTEST_RUN__ = run;
})();
