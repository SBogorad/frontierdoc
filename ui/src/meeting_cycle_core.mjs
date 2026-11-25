// FrontierDoc v58.0.0 — Ядро сквозного пилотного цикла + офлайн-двойник PreMeetingAnalyzer (PM-01..PM-07).
// Clean-Room, MIT, 0 внешних зависимостей. Совместимо с FrontierPotentialGuard и PreMeetingAnalyzer.

export const ITEM_STATUSES = {
  open: { id: "open", label: "В работе" },
  overdue: { id: "overdue", label: "Просрочено" },
  blocked: { id: "blocked", label: "Есть блокер" },
  done: { id: "done", label: "Исполнено" },
};

const DEFAULT_CHRONIC_DEFERRALS = 3;
const DEFAULT_MIN_PER_ITEM = 7;

export function detectDependencyCycles(items) {
  const byId = new Map(items.map((it) => [it.item_id, it]));
  const color = new Map(); // 0=white, 1=gray, 2=black
  const stack = [];
  const cycles = [];

  function dfs(id) {
    color.set(id, 1);
    stack.push(id);
    const node = byId.get(id);
    const deps = node && Array.isArray(node.depends_on) ? node.depends_on : [];
    for (const dep of deps) {
      if (!byId.has(dep)) continue;
      const c = color.get(dep) || 0;
      if (c === 1) {
        const idx = stack.indexOf(dep);
        cycles.push(stack.slice(idx).concat(dep));
      } else if (c === 0) {
        dfs(dep);
      }
    }
    stack.pop();
    color.set(id, 2);
  }

  for (const it of items) {
    if ((color.get(it.item_id) || 0) === 0) dfs(it.item_id);
  }
  return cycles;
}

export function findCriticalPath(items, cycleNodes) {
  const byId = new Map(items.map((it) => [it.item_id, it]));
  const memo = new Map();

  function longestFrom(id) {
    if (cycleNodes.has(id)) return [];
    if (memo.has(id)) return memo.get(id);
    const node = byId.get(id);
    if (!node || node.status === "done" || node.status === "closed") {
      memo.set(id, []);
      return [];
    }
    let bestTail = [];
    for (const dep of node.depends_on || []) {
      if (!byId.has(dep) || cycleNodes.has(dep)) continue;
      const cand = longestFrom(dep);
      if (cand.length > bestTail.length) bestTail = cand;
    }
    const path = [id].concat(bestTail);
    memo.set(id, path);
    return path;
  }

  let best = [];
  for (const it of items) {
    const p = longestFrom(it.item_id);
    if (p.length > best.length) best = p;
  }
  return best;
}

// Точный офлайн-двойник FrontierDoc.PreMeetingAnalyzer.analyze/3 (PM-01..PM-07)
export function analyzePreMeeting(rawItems = [], rawProfiles = [], opts = {}) {
  const nowUnix = Number(opts.now_unix ?? Math.floor(Date.now() / 1000));
  const chronicLimit = Number(opts.chronic_deferral_limit ?? DEFAULT_CHRONIC_DEFERRALS);
  const minPerItem = Number(opts.min_per_item ?? DEFAULT_MIN_PER_ITEM);

  const items = (Array.isArray(rawItems) ? rawItems : []).map((r, i) => ({
    item_id: String(r.item_id || r.id || `ACT-${i + 1}`),
    title: String(r.title || ""),
    owner_id: String(r.owner_id || "unassigned"),
    status: String(r.status || "open").toLowerCase(),
    due_unix: Number(r.due_unix ?? (r.due_utc ? Math.floor(Date.parse(r.due_utc) / 1000) : 0)),
    deferral_count: Math.max(Math.trunc(Number(r.deferral_count) || 0), 0),
    depends_on: Array.isArray(r.depends_on) ? r.depends_on.map(String) : [],
  }));

  const overloadedOwners = new Set();
  for (const p of Array.isArray(rawProfiles) ? rawProfiles : []) {
    const cap = Math.floor((Number(p.daily_capacity_min) || 480) * (Number(p.max_load_ratio) || 0.85));
    if ((Number(p.assigned_min) || 0) > cap) {
      overloadedOwners.add(String(p.employee_id || "unknown"));
    }
  }

  const cycles = detectDependencyCycles(items);
  const cycleNodeSet = new Set(cycles.flat());
  const criticalPath = findCriticalPath(items, cycleNodeSet);

  const agendaItems = [];
  const autoClearedItems = [];
  let overdueCount = 0;
  let chronicCount = 0;
  let overloadedCount = 0;

  for (const it of items) {
    const isClosed = it.status === "done" || it.status === "closed";
    const overdueSec = !isClosed && it.due_unix > 0 && nowUnix > it.due_unix ? nowUnix - it.due_unix : 0;
    const isOverdue = overdueSec > 0;
    const isChronic = !isClosed && it.deferral_count >= chronicLimit;
    const inCycle = cycleNodeSet.has(it.item_id);
    const ownerOverloaded = !isClosed && overloadedOwners.has(it.owner_id);

    const reasons = [];
    if (isOverdue) { reasons.push("overdue"); overdueCount += 1; }
    if (isChronic) { reasons.push("chronic_deferral"); chronicCount += 1; }
    if (inCycle) { reasons.push("dependency_cycle"); }
    if (ownerOverloaded) { reasons.push("owner_overloaded"); overloadedCount += 1; }

    const entry = Object.assign({}, it, {
      overdue_sec: overdueSec,
      blocker_reasons: reasons,
      requires_live_discussion: reasons.length > 0,
    });
    if (entry.requires_live_discussion) agendaItems.push(entry);
    else autoClearedItems.push(entry);
  }

  const decision =
    overdueCount === 0 && chronicCount === 0 && overloadedCount === 0 && cycles.length === 0
      ? "zero_meeting_approved"
      : "live_meeting_required";

  return {
    decision,
    decision_label:
      decision === "zero_meeting_approved"
        ? "Нулевое совещание одобрено (конфликтов 0)"
        : "Требуется разбор блокеров на совещании",
    agenda_items: agendaItems,
    auto_cleared_items: autoClearedItems,
    cycles,
    critical_path: criticalPath,
    overloaded_owners: Array.from(overloadedOwners).sort(),
    metrics: {
      total_items: items.length,
      agenda_items_count: agendaItems.length,
      auto_cleared_count: autoClearedItems.length,
      overdue_count: overdueCount,
      chronic_deferral_count: chronicCount,
      cycle_count: cycles.length,
      overloaded_items_count: overloadedCount,
      estimated_meeting_min_saved: autoClearedItems.length * minPerItem,
    },
  };
}

export function reviewPriorActionItems(items = [], nowIso = new Date().toISOString()) {
  const nowUnix = Math.floor((Date.parse(nowIso) || Date.now()) / 1000);
  const report = analyzePreMeeting(items, [], { now_unix: nowUnix });
  return {
    reviewed_at_utc: nowIso,
    report,
    agenda_attention: report.agenda_items,
    zero_meeting_ready: report.decision === "zero_meeting_approved",
  };
}

export function createProtocolRecord(raw = {}) {
  const decisions = Array.isArray(raw.decisions) ? raw.decisions.filter((d) => String(d || "").trim().length > 0) : [];
  return {
    protocol_id: String(raw.protocol_id || "PROT-" + Date.now()),
    meeting_title: String(raw.meeting_title || "Рабочее совещание"),
    held_at_utc: String(raw.held_at_utc || new Date().toISOString()),
    quorum_confirmed: raw.quorum_confirmed !== false,
    decisions,
    valid: decisions.length > 0 && raw.quorum_confirmed !== false,
  };
}

export function issueActionItemWithGuard(guard, ownerProfile, itemDraft) {
  const title = String((itemDraft && itemDraft.title) || "").trim();
  const ownerId = String((itemDraft && itemDraft.owner_id) || "").trim();
  const deadlineHours = Number((itemDraft && itemDraft.deadline_hours) ?? 0);
  const durationMin = Math.max(Math.trunc(Number((itemDraft && itemDraft.duration_min) ?? 30)), 5);

  if (!title || title.length < 6) {
    return { allowed: false, code: "empty_action_title", reason: "Укажите содержательную формулировку поручения (не менее 6 символов)." };
  }
  if (!ownerId) {
    return { allowed: false, code: "missing_responsible_executor", reason: "Не назначен ответственный исполнитель поручения." };
  }
  if (!Number.isFinite(deadlineHours) || deadlineHours <= 0) {
    return { allowed: false, code: "invalid_deadline_hours", reason: "Срок исполнения должен быть больше 0 часов." };
  }

  if (guard && typeof guard.evaluateAssignment === "function" && ownerProfile) {
    const check = guard.evaluateAssignment(ownerProfile, {
      id: itemDraft.id || "new-action",
      category: "core",
      duration_min: durationMin,
      urgent: Boolean(itemDraft.urgent),
    });
    if (check.decision === "deny") {
      return {
        allowed: false,
        code: check.code || "overload_cap_exceeded",
        reason: check.reason || "Исполнитель перегружен выше безопасного потолка 85%",
        guard_result: check,
      };
    }
  }

  return {
    allowed: true,
    action_item: {
      id: String(itemDraft.id || "ACT-" + Date.now()),
      title,
      owner_id: ownerId,
      deadline_hours: deadlineHours,
      duration_min: durationMin,
      status: "open",
      status_label: ITEM_STATUSES.open.label,
      report_text: "",
    },
  };
}

export function closeActionItem(item, reportText) {
  const text = String(reportText || "").trim();
  if (text.length < 10) {
    return {
      closed: false,
      code: "execution_report_too_short",
      reason: "Для закрытия поручения нужен краткий отчёт об исполнении (от 10 символов).",
    };
  }
  return {
    closed: true,
    action_item: Object.assign({}, item, {
      status: "done",
      status_label: ITEM_STATUSES.done.label,
      report_text: text,
      closed_at_utc: new Date().toISOString(),
    }),
  };
}
