/* FrontierDoc v56.0.0 — Offline Potential & Overload Guard (Clean-Room, MIT)
 * Deterministic JS mirror of FrontierDoc.PotentialGuard for APK/PWA airplane mode.
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.FrontierPotentialGuard = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  const DEFAULT_MAX_LOAD_RATIO = 0.85;
  const DEFAULT_FAIRNESS_SKEW_LIMIT = 1.35;

  function maxInt(v, floorVal) {
    const n = Number(v);
    if (!Number.isFinite(n)) return floorVal;
    return Math.max(Math.trunc(n), floorVal);
  }

  function clampRatio(r) {
    const n = Number(r);
    if (Number.isFinite(n) && n > 0.1 && n <= 1.0) return n;
    return DEFAULT_MAX_LOAD_RATIO;
  }

  function round4(n) {
    return Math.round(n * 10000) / 10000;
  }

  function sanitizeProfile(raw) {
    const src = raw && typeof raw === "object" ? raw : {};
    return {
      employee_id: String(src.employee_id || "unknown"),
      role: String(src.role || "specialist"),
      skills: Array.isArray(src.skills) ? src.skills.map(String) : [],
      growth_skills: Array.isArray(src.growth_skills) ? src.growth_skills.map(String) : [],
      daily_capacity_min: maxInt(src.daily_capacity_min ?? 480, 60),
      assigned_min: maxInt(src.assigned_min ?? 0, 0),
      routine_min: maxInt(src.routine_min ?? 0, 0),
      focus_window_active: src.focus_window_active === true,
      max_load_ratio: clampRatio(src.max_load_ratio)
    };
  }

  function evaluateAssignment(rawProfile, rawTask) {
    const profile = sanitizeProfile(rawProfile);
    const task = rawTask && typeof rawTask === "object" ? rawTask : {};
    const duration = maxInt(task.duration_min ?? 0, 0);
    const category = String(task.category || "core");
    const urgent = task.urgent === true;

    const capMin = Math.floor(profile.daily_capacity_min * profile.max_load_ratio);
    const projectedMin = profile.assigned_min + duration;
    const projectedRatio = round4(projectedMin / profile.daily_capacity_min);

    if (category === "routine" && profile.focus_window_active && !urgent) {
      return {
        decision: "deny",
        code: "focus_window_protected",
        reason: "Окно фокуса защищено: рутинная задача перенаправлена в очередь авточерновиков",
        suggested_action: "auto_draft_or_defer",
        projected_ratio: projectedRatio
      };
    }

    if (projectedMin > capMin) {
      return {
        decision: "deny",
        code: "overload_cap_exceeded",
        reason: "Превышен безопасный потолок загрузки смены",
        cap_min: capMin,
        projected_min: projectedMin,
        projected_ratio: projectedRatio,
        suggested_action: "rebalance_to_peer"
      };
    }

    return {
      decision: "allow",
      employee_id: profile.employee_id,
      remaining_safe_min: capMin - projectedMin,
      projected_ratio: projectedRatio
    };
  }

  function scoreTask(profile, task) {
    const req = Array.isArray(task.required_skills) ? task.required_skills.map(String) : [];
    const impact = maxInt(task.impact ?? 1, 1);
    const coreHits = req.filter((s) => profile.skills.includes(s)).length;
    const growthHits = req.filter((s) => profile.growth_skills.includes(s)).length;
    return impact * 10 + coreHits * 25 + growthHits * 15;
  }

  function recommendTasks(rawProfile, tasks) {
    const profile = sanitizeProfile(rawProfile);
    const list = Array.isArray(tasks) ? tasks : [];
    const capMin = Math.floor(profile.daily_capacity_min * profile.max_load_ratio);

    const routineOffload = [];
    const coreTasks = [];
    for (const t of list) {
      if (String((t && t.category) || "core") === "routine") {
        routineOffload.push(t);
      } else {
        coreTasks.push(t);
      }
    }

    const scoredCore = coreTasks
      .map((t) => ({ score: scoreTask(profile, t), task: t }))
      .sort((a, b) => b.score - a.score);

    const focusTasks = [];
    const deferred = [];
    let usedMin = profile.assigned_min;

    for (const item of scoredCore) {
      const dur = maxInt(item.task && item.task.duration_min ? item.task.duration_min : 0, 0);
      if (focusTasks.length < 3 && usedMin + dur <= capMin) {
        focusTasks.push(Object.assign({}, item.task, { potential_score: item.score }));
        usedMin += dur;
      } else {
        deferred.push(item.task);
      }
    }

    const savedRoutineMin = routineOffload.reduce(
      (acc, t) => acc + maxInt(t && t.duration_min ? t.duration_min : 0, 0),
      0
    );

    return {
      employee_id: profile.employee_id,
      focus_tasks: focusTasks,
      routine_offload: routineOffload,
      deferred: deferred,
      saved_routine_min: savedRoutineMin,
      projected_assigned_min: usedMin,
      safe_cap_min: capMin
    };
  }

  function checkTeamFairness(rawProfiles, skewLimit = DEFAULT_FAIRNESS_SKEW_LIMIT) {
    const profiles = Array.isArray(rawProfiles) ? rawProfiles.map(sanitizeProfile) : [];
    if (profiles.length === 0) {
      return { status: "ok", median_ratio: 0, max_ratio: 0, overloaded_ids: [], skewed_ids: [] };
    }

    const ratios = profiles.map((p) => ({
      id: p.employee_id,
      ratio: round4(p.assigned_min / p.daily_capacity_min),
      cap: p.max_load_ratio
    }));

    const sorted = ratios.map((r) => r.ratio).sort((a, b) => a - b);
    const mid = Math.floor(sorted.length / 2);
    const median =
      sorted.length % 2 === 1 ? sorted[mid] : round4((sorted[mid - 1] + sorted[mid]) / 2);
    const maxVal = sorted[sorted.length - 1];

    const overloadedIds = ratios.filter((r) => r.ratio > r.cap).map((r) => r.id);
    const skewedIds =
      median > 0
        ? ratios.filter((r) => r.ratio > round4(median * skewLimit)).map((r) => r.id)
        : [];

    return {
      status: overloadedIds.length === 0 && skewedIds.length === 0 ? "ok" : "rebalance_required",
      median_ratio: median,
      max_ratio: maxVal,
      overloaded_ids: overloadedIds,
      skewed_ids: skewedIds
    };
  }

  return {
    DEFAULT_MAX_LOAD_RATIO,
    DEFAULT_FAIRNESS_SKEW_LIMIT,
    sanitizeProfile,
    evaluateAssignment,
    recommendTasks,
    checkTeamFairness
  };
});
