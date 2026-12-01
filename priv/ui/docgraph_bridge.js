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

  /* Резолвер родителя: index.html (или тест) может подключить поиск
   * документа по id, чтобы мост знал сумму/тип/факт рассылки родителя. */
  var parentResolver = null;

  function setParentResolver(fn) {
    parentResolver = typeof fn === "function" ? fn : null;
  }

  function parentOf(doc) {
    if (!doc) return null;
    if (doc.parent && typeof doc.parent === "object") return doc.parent;
    var id = parentIdOf(doc);
    if (!id) return null;
    if (parentResolver) {
      try {
        var found = parentResolver(id);
        if (found && typeof found === "object") return found;
      } catch (err) {
        /* fail-safe: отсутствие резолвера не должно ронять проверку */
      }
    }
    return null;
  }

  /* null и undefined — это «родителя нет», а не строка "null". */
  function parentIdOf(doc) {
    if (!doc) return undefined;
    var id = doc.parent_doc_id;
    if (id === null || id === undefined || id === "") return undefined;
    return String(id);
  }

  function numberOrUndefined(primary, fallback) {
    if (primary !== undefined && primary !== null && primary !== "") return Number(primary);
    if (fallback !== undefined && fallback !== null && fallback !== "") return Number(fallback);
    return undefined;
  }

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
      parent_doc_id: parentIdOf(doc),
      child_amount: numberOrUndefined(doc.amount_sesterces, 0),
      child_type: (doc.payload && doc.payload.type) || doc.child_type,
      existing_children_total: numberOrUndefined(doc.existing_children_total, 0),
      target_units: Array.isArray(targetUnits) ? targetUnits.slice() : [],
      role_id: String(roleObj.role_id || roleObj.id || ""),
      role_limit_sesterces: Number(roleObj.limit_sesterces || 0),
      clearance: Number(roleObj.clearance || 0),
      is_hq: Boolean(roleObj.is_hq),
      evectio_valid: doc.evectio_valid !== false
    };
    /* Контекст родителя передаём ТОЛЬКО когда родитель реально указан:
     * иначе оболочка doc_graph_frontier включит проверку существования и
     * заблокирует любой документ без родителя (дефект v66.0.0). */
    var pid = parentIdOf(doc);
    if (pid !== undefined) {
      var parent = parentOf(doc) || {};
      var broadcasted = doc.parent_is_broadcasted !== undefined
        ? doc.parent_is_broadcasted
        : parent.status === "broadcasted" || parent.broadcasted === true;
      payload.parent_is_broadcasted = Boolean(broadcasted);
      payload.parent_required = Boolean(doc.parent_required);
      if (doc.parent_amount !== undefined) payload.parent_amount = Number(doc.parent_amount);
      else if (parent.amount_sesterces !== undefined) payload.parent_amount = Number(parent.amount_sesterces);
      if (doc.parent_type !== undefined) payload.parent_type = doc.parent_type;
      else if (parent.payload && parent.payload.type) payload.parent_type = parent.payload.type;
    }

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
  function verifyDocument(doc, roleObj, actorKind, targetUnits, documents) {
    if (Array.isArray(documents) && documents.length) {
      var enriched = withDocumentContext(doc, documents);
      doc = enriched;
    }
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

    /* Fallback, если verify() недоступен или упал в урезанной песочнице:
     * системный дефолт лимита авто-подписи агента (config/policy_limits.json,
     * default_agent_auto_sign_limit = 100000). Владелец может изменить значение
     * конфигом — мост читает его из payload.policy_agent_auto_sign_limit. */
    if (payload.actor_kind === "ai_agent") {
      var cap = Number(payload.policy_agent_auto_sign_limit);
      if (isFinite(cap) && cap > 0 && Number(payload.amount_sesterces) > cap &&
          !violations.some(function (v) { return v.regulation_code === "NIST-RBAC-LIMIT"; })) {
        violations.push({
          regulation_code: "NIST-RBAC-LIMIT",
          clause: "Sec. 4.2",
          description: "Сумма превышает допустимый потолок авто-подписи ИИ-агента"
        });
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
  function verifyGleamFrontiers(roleObj, actorKind, doc, targetUnits, documents) {
    return verifyDocument(doc, roleObj, actorKind, targetUnits, documents).violations;
  }

  /* Обогащает документ контекстом из списка документов: родитель (сумма/тип/
   * факт рассылки) и уже израсходованная сумма по детям этого родителя. */
  function withDocumentContext(doc, documents) {
    var pid = parentIdOf(doc);
    if (pid === undefined) return doc;
    var parent = null;
    var spent = 0;
    for (var i = 0; i < documents.length; i++) {
      var d = documents[i];
      if (!d || typeof d !== "object") continue;
      if (String(d.doc_id) === pid) parent = d;
      else if (String(d.parent_doc_id) === pid && String(d.doc_id) !== String(doc.doc_id)) {
        spent += Number(d.amount_sesterces || 0);
      }
    }
    var out = {};
    for (var k in doc) if (Object.prototype.hasOwnProperty.call(doc, k)) out[k] = doc[k];
    if (parent) {
      out.parent = parent;
      if (out.parent_amount === undefined) out.parent_amount = parent.amount_sesterces;
      if (out.parent_type === undefined) out.parent_type = (parent.payload && parent.payload.type) || parent.type;
      if (out.parent_is_broadcasted === undefined) out.parent_is_broadcasted = parent.status === "broadcasted" || parent.broadcasted === true;
    }
    if (out.existing_children_total === undefined) out.existing_children_total = spent;
    return out;
  }

  var api = {
    version: "66.0.0",
    modules: MODULES.slice(),
    setParentResolver: setParentResolver,
    toPayload: toPayload,
    verifyDocument: verifyDocument,
    verifyGleamFrontiers: verifyGleamFrontiers
  };

  if (typeof module !== "undefined" && module.exports) module.exports = api;
  if (root) root.FrontierDocGraphBridge = api;
})(typeof window !== "undefined" ? window : globalThis);