// FrontierDoc v57.1 — Ядро сквозного пилотного цикла:
// «Обзор ранее выданных поручений -> Разбор совещания -> Протокол -> Поручения -> Исполнение».
// Clean-Room, MIT, 0 внешних зависимостей. Совместимо с FrontierPotentialGuard (v56.0.0).

export const ITEM_STATUSES = {
  open: { id: "open", label: "В работе" },
  overdue: { id: "overdue", label: "Просрочено" },
  blocked: { id: "blocked", label: "Есть блокер" },
  done: { id: "done", label: "Исполнено" },
};

export function reviewPriorActionItems(items = [], nowIso = new Date().toISOString()) {
  const nowMs = Date.parse(nowIso) || Date.now();
  const list = Array.isArray(items) ? items : [];
  const summary = { total: list.length, done: 0, open: 0, overdue: 0, blocked: 0 };
  const enriched = [];

  for (const raw of list) {
    const dueMs = raw.due_utc ? Date.parse(raw.due_utc) : null;
    let status = String(raw.status || "open");
    if (status !== "done" && status !== "blocked" && dueMs && dueMs < nowMs) {
      status = "overdue";
    }
    if (summary[status] !== undefined) summary[status] += 1;
    enriched.push({
      id: String(raw.id || "ACT-0"),
      title: String(raw.title || ""),
      owner_id: String(raw.owner_id || "unassigned"),
      due_utc: raw.due_utc || "",
      status,
      status_label: (ITEM_STATUSES[status] && ITEM_STATUSES[status].label) || status,
      blocker: String(raw.blocker || ""),
      duration_min: Math.max(Math.trunc(Number(raw.duration_min) || 30), 5),
    });
  }

  const agendaAttention = enriched.filter((i) => i.status === "overdue" || i.status === "blocked");
  return {
    reviewed_at_utc: nowIso,
    summary,
    items: enriched,
    agenda_attention: agendaAttention,
    zero_meeting_ready: agendaAttention.length === 0,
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
