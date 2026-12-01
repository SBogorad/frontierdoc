/* FrontierDoc v66.0.0 — мост к скомпилированному Gleam-бандлу (Волна 2, аудит №466–№469).
 *
 * Назначение: заменить рукописную `verifyGleamFrontiers` в index.html вызовами
 * СКОМПИЛИРОВАННЫХ функций из priv/ui/offline_rules.js
 * (window.__frontierOfflineRules.verifyModule / verify / verifyMatrix).
 *
 * Почему так: в бандле `doc_graph_frontier` реализует только
 * `verify_parent_exists_and_approved`, а рукописная функция была КОМПОЗИТОМ из
 * многих фронтиров (CURSUS-DIPLOMA, NIST-RBAC, UIC-406, COTIF, AI-SEC, DLP…).
 * Поэтому замена — это диспетчер по списку модулей, а не один вызов графа.
 *
 * Адаптер НЕ содержит ожидаемых кодов: он только маршрутизирует документ в
 * скомпилированные предикаты и нормализует результат в легаси-формат
 * `{regulation_code, clause, description}`. Ожидаемые векторы для
 * `E_doc_graph_parity` берутся из независимого oracle (скрипт Claude) —
 * иначе получилась бы круговая проверка «бандл против самого себя».
 *
 * 0 внешних зависимостей, 0 innerHTML, 0 alert; Clean-Room MIT.
 */
(function (root) {
  "use strict";

  var MODULES = [
    "doc_graph_frontier",
    "dispatch_frontier",
    "dlp_clearance_frontier",
    "lifecycle_frontier",
    "legal_hold_frontier",
    "eidas_signature_frontier",
    "semantic_clause_frontier",
    "opaque_permit_frontier",
    "contract_slop_frontier",
    "easd_workflow_frontier",
    "edms_ux_redline_hierarchy_frontier",
    "structured_authoring_frontier",
    "admin_feature_governance_frontier"
  ];

  function engine() {
    return root && root.__frontierOfflineRules ? root.__frontierOfflineRules : null;
  }

  /* Документ UI → payload модулей. Поля передаются «как есть»: каждый
   * скомпилированный модуль сам решает, что ему нужно (он читает только
   * известные ключи и игнорирует остальные). */
  function toPayload(doc, roleObj, actorKind, targetUnits) {
    doc = doc || {};
    roleObj = roleObj || {};
    var payload = {
      doc_id: String(doc.doc_id || ""),
      title: String(doc.title || ""),
      body_text: String(doc.body_text || ""),
      amount_sesterces: Number(doc.amount_sesterces || 0),
      actor_kind: String(actorKind || "human"),
      classification: String(doc.classification || "internal_use"),
      parent_doc_id: doc.parent_doc_id === undefined ? undefined : String(doc.parent_doc_id),
      parent_is_broadcasted: Boolean(doc.parent_is_broadcasted),
      parent_required: Boolean(doc.parent_required),
      target_units: Array.isArray(targetUnits) ? targetUnits.slice() : [],
      role_id: String(roleObj.role_id || roleObj.id || ""),
      role_limit_sesterces: Number(roleObj.limit_sesterces || 0),
      clearance: Number(roleObj.clearance || 0),
      is_hq: Boolean(roleObj.is_hq),
      evectio_valid: doc.evectio_valid !== false
    };
    if (doc.payload && typeof doc.payload === "object") {
      payload.util_pct = doc.payload.util_pct;
      payload.headway_min = doc.payload.headway_min;
      payload.corridor_name = doc.payload.corridor || doc.payload.corridor_name;
      payload.cargo_title = doc.payload.cargo;
      payload.axle_x10 = doc.payload.axle_x10;
      payload.is_rid = doc.payload.is_rid;
      payload.un_code = doc.payload.un_code;
      payload.period = doc.payload.period;
      payload.contract_max = doc.payload.contract_max;
      payload.type = doc.payload.type;
    }
    return payload;
  }

  function normalize(reasons) {
    var out = [];
    (reasons || []).forEach(function (item) {
      if (!item) return;
      if (typeof item === "string") {
        out.push({ regulation_code: item, clause: "", description: item });
        return;
      }
      out.push({
        regulation_code: String(item.code || item.regulation_code || ""),
        clause: String(item.clause || ""),
        description: String(item.message || item.description || "")
      });
    });
    return out;
  }

  /* Прогон по списку модулей. Возвращает {violations, per_module, modules_checked}. */
  function verifyDocument(doc, roleObj, actorKind, targetUnits) {
    var e = engine();
    if (!e || typeof e.verifyModule !== "function") {
      return { violations: [], per_module: {}, modules_checked: 0, engine: "unavailable" };
    }
    var payload = toPayload(doc, roleObj, actorKind, targetUnits);
    var violations = [];
    var perModule = {};
    var checked = 0;

    MODULES.forEach(function (name) {
      if (e.modules && e.modules.indexOf && e.modules.indexOf(name) === -1) return;
      var res;
      try {
        res = e.verifyModule(name, payload);
      } catch (err) {
        perModule[name] = { allowed: false, error: String(err && err.message ? err.message : err) };
        return;
      }
      checked += 1;
      perModule[name] = { allowed: Boolean(res && res.allowed), reason_codes: (res && res.reason_codes) || [] };
      if (res && res.allowed === false) {
        normalize(res.reason_codes).forEach(function (v) { violations.push(v); });
      }
    });

    /* Потолок ИИ-агента (NIST-RBAC-LIMIT) считается полным путём verify(),
     * а не отдельным модулем: переносим только этот код, чтобы не менять
     * результаты графа и не дублировать нарушения. */
    if (typeof e.verify === "function") {
      try {
        var full = e.verify({
          doc_id: payload.doc_id,
          title: payload.title,
          body_text: payload.body_text,
          amount_sesterces: payload.amount_sesterces,
          role_id: payload.role_id,
          actor_kind: payload.actor_kind,
          classification: payload.classification
        });
        var codes = (full && full.reason_codes) || [];
        var hasRbLimit = codes.indexOf("NIST-RBAC-LIMIT") !== -1;
        var already = violations.some(function (v) { return v.regulation_code === "NIST-RBAC-LIMIT"; });
        if (hasRbLimit && !already) {
          violations.push({
            regulation_code: "NIST-RBAC-LIMIT",
            clause: "Sec. 4.2",
            description: "Сумма превышает допустимый потолок для ИИ-агента"
          });
        }
      } catch (err) {
        /* fail-safe: потолок не должен ронять офлайн-движок */
      }
    }

    return {
      violations: violations,
      per_module: perModule,
      modules_checked: checked,
      engine: e.engine_version || "unknown"
    };
  }

  /* Совместимость с легаси-вызовом: тот же контракт, что у verifyGleamFrontiers. */
  function verifyGleamFrontiers(roleObj, actorKind, doc, targetUnits) {
    return verifyDocument(doc, roleObj, actorKind, targetUnits).violations;
  }

  var api = {
    version: "66.0.0",
    modules: MODULES.slice(),
    toPayload: toPayload,
    verifyDocument: verifyDocument,
    verifyGleamFrontiers: verifyGleamFrontiers
  };

  if (typeof module !== "undefined" && module.exports) module.exports = api;
  if (root) root.FrontierDocGraphBridge = api;
})(typeof window !== "undefined" ? window : globalThis);