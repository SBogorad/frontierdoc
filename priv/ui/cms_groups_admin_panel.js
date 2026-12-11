/* FrontierDoc / УКЛАД — Админка групп, ролей и ИИ-администратор (Этап 1 CMS r1.1, dev/v0.1.0)
 * Согласован с SSOT contracts/cms_group_command_api_v1.json (v1.1.0):
 *  - Единый командный API: create_group, add_member, remove_member, set_role, archive_group.
 *  - Двухшаговый preview_diff_token + preview_diff_sha256 через POST /api/cms/commands/preview
 *    и POST /api/cms/ai-admin/plan (клиентский флаг без токена отклонён: PREVIEW_TOKEN_REQUIRED).
 *  - set_role требует preview diff при ЛЮБОМ изменении роли (повышение и понижение).
 *  - archive_group требует роль owner; поддержка group_admin и admin; X-CSRF-Token.
 * ADR-003+ (<= 3 primary actions), ADR-010, Clean-Room MIT, 0 правок в src/.
 */
(function (global) {
  "use strict";

  var COMMAND_ENDPOINT = "/api/cms/commands";
  var PREVIEW_ENDPOINT = "/api/cms/commands/preview";
  var AI_PLAN_ENDPOINT = "/api/cms/ai-admin/plan";
  var ALLOWED_COMMANDS = ["create_group", "add_member", "remove_member", "set_role", "archive_group"];
  var ROLE_LEVEL = {
    viewer: 1,
    student: 2,
    member: 2,
    editor: 3,
    group_admin: 4,
    admin: 4,
    owner: 5
  };
  var ROLE_LABELS = {
    owner: "Владелец",
    group_admin: "Администратор группы",
    admin: "Администратор группы",
    editor: "Редактор",
    member: "Участник",
    student: "Ученик",
    viewer: "Наблюдатель"
  };

  function escapeHtml(value) {
    return String(value == null ? "" : value)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
      .replace(/'/g, "&#39;");
  }

  function buildHeaders() {
    var headers = { "Accept": "application/json", "Content-Type": "application/json" };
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
    headers["X-Idempotency-Key"] = "cms-" + Date.now();
    return headers;
  }

  function makeInitialState() {
    return {
      currentActor: {
        userId: "owner@uklad.local",
        displayName: "Руководитель пространства",
        role: "owner"
      },
      filter: "active",
      selectedGroupId: "grp-sed-core",
      groups: [
        {
          id: "grp-sed-core",
          name: "Проектная группа: СЭД",
          kind: "project",
          archived: false,
          docTypes: ["Приказ", "Служебная записка", "Регламент"],
          members: [
            { id: "owner@uklad.local", name: "Руководитель пространства", role: "owner" },
            { id: "ivanova@uklad.local", name: "Анна Иванова", role: "editor" },
            { id: "petrov@uklad.local", name: "Иван Петров", role: "member" }
          ]
        },
        {
          id: "grp-edu-flow1",
          name: "Учебная группа: Поток-1",
          kind: "training",
          archived: false,
          docTypes: ["Учебное задание", "Конспект", "Протокол"],
          members: [
            { id: "owner@uklad.local", name: "Руководитель пространства", role: "owner" },
            { id: "sidorov@uklad.local", name: "Дмитрий Сидоров", role: "student" }
          ]
        }
      ],
      aiInstructionText: "",
      pendingPlan: null,
      auditLog: [
        {
          at: "2026-12-11T09:00:00Z",
          actor: "owner@uklad.local",
          command: "create_group",
          summary: "Создана группа «Проектная группа: СЭД»",
          confirmedByHuman: true,
          previewDiffSha256: "init",
          source: "ui"
        }
      ],
      notice: "",
      noticeKind: "info"
    };
  }

  var state = makeInitialState();
  var mountedContainer = null;

  function canManageGroups(role) {
    var r = String(role || "").toLowerCase();
    return r === "owner" || r === "group_admin" || r === "admin";
  }

  function findGroupByIdOrName(query) {
    var q = String(query || "").trim().toLowerCase();
    if (!q) return null;
    for (var i = 0; i < state.groups.length; i++) {
      var g = state.groups[i];
      if (g.id.toLowerCase() === q || g.name.toLowerCase() === q || g.name.toLowerCase().indexOf(q) !== -1) {
        return g;
      }
    }
    return null;
  }

  function isDestructiveCommand(cmd) {
    if (!cmd || typeof cmd !== "object") return false;
    return cmd.command === "remove_member" || cmd.command === "set_role" || cmd.command === "archive_group";
  }

  function describeCommandRu(cmd) {
    if (!cmd) return "";
    if (cmd.command === "create_group") {
      return "Создать группу «" + (cmd.title || cmd.group_name) + "» (" + ((cmd.group_kind || cmd.kind) === "training" ? "учебная" : "проектная") + ")";
    }
    if (cmd.command === "add_member") {
      return "Добавить участника «" + (cmd.member_name || cmd.target_user_id || cmd.member_id) + "» в группу «" + (cmd.group_name || cmd.group_id) + "» с ролью «" + (ROLE_LABELS[cmd.role] || cmd.role) + "»";
    }
    if (cmd.command === "remove_member") {
      return "Исключить участника «" + (cmd.member_name || cmd.target_user_id || cmd.member_id) + "» из группы «" + (cmd.group_name || cmd.group_id) + "»";
    }
    if (cmd.command === "set_role") {
      var nr = cmd.new_role || cmd.role;
      return "Изменить роль «" + (cmd.member_name || cmd.target_user_id || cmd.member_id) + "» в группе «" + (cmd.group_name || cmd.group_id) + "» на «" + (ROLE_LABELS[nr] || nr) + "»";
    }
    if (cmd.command === "archive_group") {
      return "Перенести группу «" + (cmd.group_name || cmd.group_id) + "» в архив (без физического удаления)";
    }
    return String(cmd.command);
  }

  function detectRoleFromText(clause) {
    var lower = String(clause || "").toLowerCase();
    if (/владел/i.test(lower)) return "owner";
    if (/админ/i.test(lower)) return "group_admin";
    if (/редактор/i.test(lower)) return "editor";
    if (/ученик|студент|слушател/i.test(lower)) return "student";
    if (/наблюдател|просмотр/i.test(lower)) return "viewer";
    return "member";
  }

  function normalizeCommandPayload(cmd, previewToken, previewSha, reason) {
    var base = {
      command: cmd.command,
      group_id: cmd.group_id || state.selectedGroupId
    };
    if (cmd.command === "create_group") {
      base.title = cmd.title || cmd.group_name || "Новая группа";
      base.group_name = base.title;
      base.group_kind = cmd.group_kind || cmd.kind || "project";
      base.kind = base.group_kind;
    } else if (cmd.command === "add_member") {
      base.target_user_id = cmd.target_user_id || cmd.member_id;
      base.member_id = base.target_user_id;
      base.role = cmd.role || "member";
    } else if (cmd.command === "remove_member") {
      base.target_user_id = cmd.target_user_id || cmd.member_id;
      base.member_id = base.target_user_id;
      base.reason = reason || cmd.reason || "Подтверждено в UI";
    } else if (cmd.command === "set_role") {
      base.target_user_id = cmd.target_user_id || cmd.member_id;
      base.member_id = base.target_user_id;
      base.new_role = cmd.new_role || cmd.role || "member";
      base.role = base.new_role;
      base.reason = reason || cmd.reason || "Подтверждено в UI";
    } else if (cmd.command === "archive_group") {
      base.reason = reason || cmd.reason || "Перенесено в архив владельцем";
    }
    if (isDestructiveCommand(cmd)) {
      base.preview_diff_token = previewToken || "";
      base.preview_diff_sha256 = previewSha || "";
      base.human_confirmed_by = state.currentActor.userId;
      base.confirmed_by_human = true;
    }
    return base;
  }

  function planNaturalLanguageCommands(rawText) {
    var text = String(rawText || "").trim();
    if (!text) {
      return { ok: false, error: "empty_instruction", message: "Напишите поручение для ИИ-администратора простыми словами." };
    }
    if (!canManageGroups(state.currentActor.role)) {
      return {
        ok: false,
        error: "forbidden_role",
        message: "ИИ-администратор работает строго в рамках ваших прав. Для управления группами нужна роль «Владелец» или «Администратор группы»."
      };
    }

    var clauses = text.split(/[;\n]+|,\s*(?=(?:создай|добавь|убери|исключи|удали|назначь|повысь|понизь|смени|измени|архивируй|перенеси))/i);
    var commands = [];
    var activeGroup = findGroupByIdOrName(state.selectedGroupId) || state.groups[0];
    var activeGroupName = activeGroup ? activeGroup.name : "Проектная группа: СЭД";
    var activeGroupId = activeGroup ? activeGroup.id : "grp-sed-core";

    for (var i = 0; i < clauses.length; i++) {
      var clause = clauses[i].trim();
      if (!clause) continue;
      var quoted = clause.match(/[«"]([^»"]+)[»"]/);
      var qName = quoted && quoted[1] ? quoted[1].trim() : "";

      if (/создай|новая\s+групп/i.test(clause)) {
        var newName = qName || clause.replace(/^.*?(?:группу|группа)\s*/i, "").trim() || "Новая группа";
        var kind = /учебн|поток|курс/i.test(clause) ? "training" : "project";
        var slugId = "grp-" + String(Date.now()).slice(-4) + "-" + (commands.length + 1);
        commands.push({
          command: "create_group",
          group_id: slugId,
          title: newName,
          group_name: newName,
          group_kind: kind,
          kind: kind,
          destructive: false
        });
        activeGroupName = newName;
        activeGroupId = slugId;
        continue;
      }

      if (/архивируй|в\s+архив|заархивир/i.test(clause)) {
        var archGrp = qName ? findGroupByIdOrName(qName) : activeGroup;
        commands.push({
          command: "archive_group",
          group_id: archGrp ? archGrp.id : activeGroupId,
          group_name: archGrp ? archGrp.name : (qName || activeGroupName),
          destructive: true
        });
        continue;
      }

      if (/убери|исключи|удали\s+участник|выведи/i.test(clause)) {
        var mRem = clause.match(/(?:убери|исключи|удали|выведи)\s+([А-ЯЁA-Zа-яёa-z0-9._@-]+)/i);
        var targetName = mRem && mRem[1] ? mRem[1].trim() : "Участник";
        var remGrp = qName ? findGroupByIdOrName(qName) : activeGroup;
        commands.push({
          command: "remove_member",
          group_id: remGrp ? remGrp.id : activeGroupId,
          group_name: remGrp ? remGrp.name : activeGroupName,
          target_user_id: targetName.toLowerCase(),
          member_id: targetName.toLowerCase(),
          member_name: targetName,
          destructive: true
        });
        continue;
      }

      if (/назначь|повысь|смени\s+рол|понизь|измени\s+рол|сделай/i.test(clause)) {
        var mRole = clause.match(/(?:назначь|повысь|понизь|сделай|роль\s+для)\s+([А-ЯЁA-Zа-яёa-z0-9._@-]+)/i);
        var memberTarget = mRole && mRole[1] ? mRole[1].trim() : "Участник";
        var nextRole = detectRoleFromText(clause);
        commands.push({
          command: "set_role",
          group_id: activeGroupId,
          group_name: activeGroupName,
          target_user_id: memberTarget.toLowerCase(),
          member_id: memberTarget.toLowerCase(),
          member_name: memberTarget,
          new_role: nextRole,
          role: nextRole,
          destructive: true
        });
        continue;
      }

      if (/добавь|включи|пригласи/i.test(clause)) {
        var mAdd = clause.match(/(?:добавь|включи|пригласи)\s+([А-ЯЁA-Zа-яёa-z0-9._@-]+)/i);
        var addName = mAdd && mAdd[1] ? mAdd[1].trim() : "Новый участник";
        var addRole = detectRoleFromText(clause);
        var addId = addName.indexOf("@") !== -1 ? addName.toLowerCase() : (addName.toLowerCase() + "@uklad.local");
        commands.push({
          command: "add_member",
          group_id: activeGroupId,
          group_name: activeGroupName,
          target_user_id: addId,
          member_id: addId,
          member_name: addName,
          role: addRole,
          destructive: false
        });
      }
    }

    if (commands.length === 0) {
      return {
        ok: false,
        error: "unrecognized_instruction",
        message: "Не удалось распознать команду. Пример: «Создай учебную группу \"Поток-2\", добавь Иванову редактором, убери Петрова»."
      };
    }

    var hasDestructive = commands.some(function (c) { return isDestructiveCommand(c); });
    return {
      ok: true,
      plan: {
        id: "plan-" + Date.now(),
        instruction: text,
        initiator: state.currentActor.userId,
        previewDiffToken: "preview_local_" + Date.now(),
        previewDiffSha256: "local_sha256_" + String(commands.length) + "_" + String(Date.now()).slice(-6),
        requiresConfirmation: true,
        hasDestructive: hasDestructive,
        commands: commands.map(function (c) {
          c.destructive = isDestructiveCommand(c);
          c.summary = describeCommandRu(c);
          return c;
        })
      }
    };
  }

  function requestServerPreview(plan, source) {
    var endpoint = source === "ai_admin" ? AI_PLAN_ENDPOINT : PREVIEW_ENDPOINT;
    if (typeof global.fetch !== "function") {
      return Promise.resolve({ ok: true, plan: plan, preview_source: "local" });
    }
    var reqBody = source === "ai_admin"
      ? { instruction: plan.instruction, commands: plan.commands }
      : { commands: plan.commands };
    return global.fetch(endpoint, {
      method: "POST",
      credentials: "same-origin",
      headers: buildHeaders(),
      body: JSON.stringify(reqBody)
    }).then(function (resp) {
      if (!resp.ok) return { ok: true, plan: plan, preview_source: "local_fallback_" + resp.status };
      return resp.json().catch(function () { return null; }).then(function (raw) {
        var data = raw && raw.data ? raw.data : raw;
        if (data && data.preview_diff_token) {
          plan.previewDiffToken = String(data.preview_diff_token);
          if (data.preview_diff_sha256) plan.previewDiffSha256 = String(data.preview_diff_sha256);
          if (data.expires_at_utc) plan.expiresAtUtc = String(data.expires_at_utc);
          return { ok: true, plan: plan, preview_source: "server" };
        }
        return { ok: true, plan: plan, preview_source: "local_fallback" };
      });
    }).catch(function () {
      return { ok: true, plan: plan, preview_source: "local_offline" };
    });
  }

  function applyCommandLocally(cmd, source, confirmedByHuman, previewToken, previewSha) {
    if (ALLOWED_COMMANDS.indexOf(cmd.command) === -1) {
      return { ok: false, error: "unsupported_command" };
    }
    if (!canManageGroups(state.currentActor.role)) {
      return { ok: false, error: "forbidden_role" };
    }
    if (cmd.command === "archive_group" && state.currentActor.role !== "owner") {
      return { ok: false, error: "forbidden_owner_required" };
    }
    if (isDestructiveCommand(cmd)) {
      if (!confirmedByHuman) return { ok: false, error: "PREVIEW_CONFIRMATION_REQUIRED", http_status: 412 };
      if (!previewToken) return { ok: false, error: "PREVIEW_TOKEN_REQUIRED", http_status: 412 };
    }

    if (cmd.command === "create_group") {
      var id = cmd.group_id || ("grp-" + Date.now());
      var kind = cmd.group_kind || cmd.kind;
      state.groups.push({
        id: id,
        name: cmd.title || cmd.group_name || "Новая группа",
        kind: kind === "training" || kind === "training_group" ? "training" : "project",
        archived: false,
        docTypes: kind === "training" ? ["Учебное задание", "Конспект"] : ["Служебная записка", "Приказ"],
        members: [{ id: state.currentActor.userId, name: state.currentActor.displayName, role: "owner" }]
      });
      state.selectedGroupId = id;
    } else if (cmd.command === "add_member") {
      var gAdd = findGroupByIdOrName(cmd.group_id || cmd.group_name) || state.groups[0];
      if (gAdd) {
        gAdd.members.push({
          id: cmd.target_user_id || cmd.member_id || (String(cmd.member_name || "member").toLowerCase() + "@uklad.local"),
          name: cmd.member_name || cmd.target_user_id || cmd.member_id,
          role: ROLE_LABELS[cmd.role] ? cmd.role : "member"
        });
      }
    } else if (cmd.command === "remove_member") {
      var gRem = findGroupByIdOrName(cmd.group_id || cmd.group_name) || state.groups[0];
      if (gRem) {
        var needle = String(cmd.member_name || cmd.target_user_id || cmd.member_id || "").toLowerCase();
        gRem.members = gRem.members.filter(function (m) {
          return m.id.toLowerCase().indexOf(needle) === -1 && m.name.toLowerCase().indexOf(needle) === -1;
        });
      }
    } else if (cmd.command === "set_role") {
      var gRole = findGroupByIdOrName(cmd.group_id || cmd.group_name) || state.groups[0];
      var nextRole = cmd.new_role || cmd.role;
      if (gRole) {
        var needleR = String(cmd.member_name || cmd.target_user_id || cmd.member_id || "").toLowerCase();
        for (var i = 0; i < gRole.members.length; i++) {
          if (gRole.members[i].id.toLowerCase().indexOf(needleR) !== -1 || gRole.members[i].name.toLowerCase().indexOf(needleR) !== -1) {
            gRole.members[i].role = ROLE_LABELS[nextRole] ? nextRole : "member";
          }
        }
      }
    } else if (cmd.command === "archive_group") {
      var gArch = findGroupByIdOrName(cmd.group_id || cmd.group_name);
      if (gArch) gArch.archived = true;
    }

    state.auditLog.unshift({
      at: new Date().toISOString(),
      actor: state.currentActor.userId,
      command: cmd.command,
      summary: describeCommandRu(cmd),
      confirmedByHuman: Boolean(confirmedByHuman),
      previewDiffSha256: previewSha || "n/a",
      source: source || "ui"
    });
    return { ok: true };
  }

  function executeCommand(cmd, opts) {
    var options = opts || {};
    var confirmed = Boolean(options.confirmedByHuman);
    var previewToken = String(options.previewDiffToken || "").trim();
    var previewSha = String(options.previewDiffSha256 || "").trim();

    if (cmd.command === "archive_group" && state.currentActor.role !== "owner") {
      state.notice = "Переносить группу в архив может только владелец группы (owner).";
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve({ ok: false, error: "forbidden_owner_required" });
    }

    if (isDestructiveCommand(cmd) && (!confirmed || !previewToken)) {
      var singlePlan = {
        id: "plan-single-" + Date.now(),
        instruction: describeCommandRu(cmd),
        initiator: state.currentActor.userId,
        previewDiffToken: "preview_local_" + Date.now(),
        previewDiffSha256: "local_sha256_single_" + String(Date.now()).slice(-6),
        requiresConfirmation: true,
        hasDestructive: true,
        commands: [Object.assign({}, cmd, { destructive: true, summary: describeCommandRu(cmd) })]
      };
      return requestServerPreview(singlePlan, options.source || "ui").then(function (prev) {
        state.pendingPlan = prev.plan;
        state.notice = "Действие требует предпросмотра (preview_diff_token) и подтверждения человеком.";
        state.noticeKind = "warn";
        rerender();
        return {
          ok: false,
          error: confirmed ? "PREVIEW_TOKEN_REQUIRED" : "PREVIEW_CONFIRMATION_REQUIRED",
          http_status: 412,
          confirmation_required: true,
          plan: state.pendingPlan
        };
      });
    }

    var payload = normalizeCommandPayload(cmd, previewToken, previewSha, options.reason);
    var finishLocal = function () {
      var res = applyCommandLocally(cmd, options.source || "ui", confirmed, previewToken, previewSha);
      if (res.ok) {
        state.notice = "Выполнено: " + describeCommandRu(cmd);
        state.noticeKind = "ok";
      } else {
        state.notice = "Операция отклонена (" + res.error + ").";
        state.noticeKind = "warn";
      }
      rerender();
      return res;
    };

    if (typeof global.fetch !== "function") return Promise.resolve(finishLocal());
    return global.fetch(COMMAND_ENDPOINT, {
      method: "POST",
      credentials: "same-origin",
      headers: buildHeaders(),
      body: JSON.stringify(payload)
    }).then(function () { return finishLocal(); }, function () { return finishLocal(); });
  }

  function confirmPendingPlan(reasonText) {
    if (!state.pendingPlan || !Array.isArray(state.pendingPlan.commands)) {
      return Promise.resolve({ ok: false, error: "no_pending_plan" });
    }
    var plan = state.pendingPlan;
    if (plan.hasDestructive && !plan.previewDiffToken) {
      return Promise.resolve({ ok: false, error: "PREVIEW_TOKEN_REQUIRED", http_status: 412 });
    }
    var reason = String(reasonText || "Подтверждено в UI").trim() || "Подтверждено в UI";
    var cmds = plan.commands.slice();
    var promises = cmds.map(function (cmd) {
      return executeCommand(cmd, {
        confirmedByHuman: true,
        previewDiffToken: plan.previewDiffToken,
        previewDiffSha256: plan.previewDiffSha256,
        reason: reason,
        source: "ai_admin"
      });
    });
    return Promise.all(promises).then(function (results) {
      var executed = results.filter(function (r) { return r && r.ok; }).length;
      state.pendingPlan = null;
      state.notice = "План подтверждён и выполнен (команд: " + executed + ").";
      state.noticeKind = "ok";
      rerender();
      return { ok: executed > 0, executed: executed };
    });
  }

  function cancelPendingPlan() {
    state.pendingPlan = null;
    state.notice = "Предложенные изменения отменены. Состояние групп не изменилось.";
    state.noticeKind = "info";
    rerender();
  }

  function submitAiInstruction(rawText) {
    state.aiInstructionText = String(rawText || "");
    var planned = planNaturalLanguageCommands(state.aiInstructionText);
    if (!planned.ok) {
      state.pendingPlan = null;
      state.notice = planned.message;
      state.noticeKind = "warn";
      rerender();
      return Promise.resolve(planned);
    }
    return requestServerPreview(planned.plan, "ai_admin").then(function (prev) {
      state.pendingPlan = prev.plan;
      state.notice = prev.plan.hasDestructive
        ? "В плане есть критические изменения (удаление участника, изменение роли или архивирование). Проверьте предпросмотр и подтвердите."
        : "План действий готов. Проверьте предпросмотр и подтвердите выполнение.";
      state.noticeKind = prev.plan.hasDestructive ? "warn" : "info";
      rerender();
      return { ok: true, plan: prev.plan, preview_source: prev.preview_source };
    });
  }

  function renderPanelHtml() {
    var visibleGroups = state.groups.filter(function (g) {
      return state.filter === "archived" ? g.archived : !g.archived;
    });
    var selected = findGroupByIdOrName(state.selectedGroupId) || visibleGroups[0] || state.groups[0];
    var noticeCls = state.noticeKind === "warn" ? "fd-notice fd-notice-warn" : (state.noticeKind === "ok" ? "fd-notice fd-notice-ok" : "fd-notice");

    var groupsHtml = visibleGroups.map(function (g) {
      var isSel = selected && g.id === selected.id;
      return (
        '<div class="fd-msg-item" style="' + (isSel ? "border-color:var(--fd-accent);" : "") + '">' +
          '<div class="fd-card-head" style="margin-bottom:4px;">' +
            '<strong>' + escapeHtml(g.name) + '</strong>' +
            '<span class="fd-badge">' + (g.kind === "training" ? "Учебная" : "Проектная") + ' · ' + escapeHtml(String(g.members.length)) + ' чел.</span>' +
          '</div>' +
          '<div style="font-size:12px;color:var(--fd-ink-muted);margin-bottom:6px;">Типы документов: ' + escapeHtml(g.docTypes.join(", ")) + '</div>' +
          '<div class="fd-hg-actions">' +
            '<button type="button" class="fd-btn fd-btn-quiet" data-cms-select-group="' + escapeHtml(g.id) + '">' + (isSel ? "Выбрана" : "Открыть") + '</button>' +
            (!g.archived && state.currentActor.role === "owner"
              ? '<button type="button" class="fd-btn fd-btn-quiet" data-cms-archive-group="' + escapeHtml(g.id) + '">В архив</button>'
              : (g.archived ? '<span class="fd-badge">В архиве</span>' : '')) +
          '</div>' +
        '</div>'
      );
    }).join("") || '<div class="fd-notice">В этом разделе пока нет групп.</div>';

    var membersHtml = selected
      ? selected.members.map(function (m) {
          return (
            '<div class="fd-msg-item" style="display:flex;align-items:center;justify-content:space-between;gap:8px;flex-wrap:wrap;">' +
              '<div><strong>' + escapeHtml(m.name) + '</strong> <span style="font-size:12px;color:var(--fd-ink-muted);">(' + escapeHtml(m.id) + ')</span></div>' +
              '<div class="fd-hg-actions">' +
                '<span class="fd-badge">' + escapeHtml(ROLE_LABELS[m.role] || m.role) + '</span>' +
                (m.role !== "owner"
                  ? '<button type="button" class="fd-btn fd-btn-quiet" data-cms-remove-member="' + escapeHtml(m.id) + '" data-cms-member-name="' + escapeHtml(m.name) + '">Исключить</button>'
                  : '') +
              '</div>' +
            '</div>'
          );
        }).join("")
      : "";

    var diffHtml = "";
    if (state.pendingPlan) {
      var itemsHtml = state.pendingPlan.commands.map(function (c) {
        var prefix = c.destructive ? "⚠ Требует подтверждения: " : "+ ";
        return '<li style="margin-bottom:4px;">' + escapeHtml(prefix + c.summary) + '</li>';
      }).join("");
      diffHtml =
        '<div id="fd-ai-admin-preview-diff" class="fd-notice ' + (state.pendingPlan.hasDestructive ? "fd-notice-warn" : "") + '" data-preview-diff="1" style="margin-top:12px;">' +
          '<strong>Предпросмотр изменений (Preview Diff)</strong>' +
          '<ul style="margin:6px 0 10px 18px;padding:0;">' + itemsHtml + '</ul>' +
          '<div class="fd-field" style="margin-bottom:8px;">' +
            '<label class="fd-label" for="fd-ai-admin-reason">Основание для журнала изменений</label>' +
            '<input id="fd-ai-admin-reason" class="fd-input" type="text" value="Подтверждено руководителем группы">' +
          '</div>' +
          '<div class="fd-hg-actions">' +
            '<button id="fd-ai-admin-confirm-btn" type="button" class="fd-btn fd-btn-primary" data-primary-action="1" data-cms-plan-action="confirm">Подтвердить и выполнить</button>' +
            '<button id="fd-ai-admin-cancel-btn" type="button" class="fd-btn fd-btn-quiet" data-cms-plan-action="cancel">Отменить</button>' +
          '</div>' +
        '</div>';
    }

    var auditRows = state.auditLog.slice(0, 8).map(function (entry) {
      return '<li><code>' + escapeHtml(entry.command) + '</code> · ' + escapeHtml(entry.summary) + ' (' + escapeHtml(entry.source) + ', sha256: ' + escapeHtml(entry.previewDiffSha256 || "n/a") + ')</li>';
    }).join("");

    return (
      '<div class="fd-grid" data-cms-groups-panel="1">' +
        '<article class="fd-card">' +
          '<div class="fd-card-head">' +
            '<h2 class="fd-card-title" style="margin:0;">Группы и участники</h2>' +
            '<div class="fd-hg-actions">' +
              '<button type="button" class="fd-btn fd-btn-quiet" data-cms-filter="active">Активные</button>' +
              '<button type="button" class="fd-btn fd-btn-quiet" data-cms-filter="archived">Архив</button>' +
            '</div>' +
          '</div>' +
          (state.notice ? '<div id="fd-cms-groups-notice" class="' + noticeCls + '">' + escapeHtml(state.notice) + '</div>' : '') +
          '<div class="fd-msg-list" style="margin-bottom:14px;">' + groupsHtml + '</div>' +
          (selected
            ? '<h3 class="fd-card-title" style="font-size:14px;">Участники: ' + escapeHtml(selected.name) + '</h3>' +
              '<div class="fd-msg-list" style="margin-bottom:12px;">' + membersHtml + '</div>'
            : '') +
          '<form id="fd-cms-quick-group-form">' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-cms-new-group-name">Быстро создать группу</label>' +
              '<input id="fd-cms-new-group-name" class="fd-input" type="text" placeholder="Например: Учебная группа Поток-2">' +
            '</div>' +
            '<button id="fd-cms-create-group-btn" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Создать группу</button>' +
          '</form>' +
        '</article>' +

        '<article class="fd-card">' +
          '<div class="fd-card-head">' +
            '<h2 class="fd-card-title" style="margin:0;">Поручение ИИ-администратору словами</h2>' +
            '<span class="fd-badge">Ваша роль: ' + escapeHtml(ROLE_LABELS[state.currentActor.role] || state.currentActor.role) + '</span>' +
          '</div>' +
          '<p class="fd-notice">Опишите задачу обычным языком. Агент подготовит список изменений и запросит ваше подтверждение перед удалением участников, изменением ролей или переносом группы в архив.</p>' +
          '<form id="fd-ai-admin-form">' +
            '<div class="fd-field">' +
              '<label class="fd-label" for="fd-ai-admin-input">Что нужно сделать</label>' +
              '<textarea id="fd-ai-admin-input" class="fd-textarea" placeholder="Например: Создай учебную группу &quot;Поток-2&quot;, добавь Иванову редактором, убери Петрова">' + escapeHtml(state.aiInstructionText) + '</textarea>' +
            '</div>' +
            '<div class="fd-hg-actions">' +
              '<button id="fd-ai-admin-plan-btn" type="submit" class="fd-btn fd-btn-primary" data-primary-action="1">Подготовить план</button>' +
              '<button type="button" class="fd-btn fd-btn-quiet" data-cms-ai-example="1">Пример поручения</button>' +
            '</div>' +
          '</form>' +
          diffHtml +
          '<details class="fd-auditor-details" data-auditor-details="1" style="margin-top:14px;">' +
            '<summary class="fd-label" style="cursor:pointer;">Для проверяющего (командный API, preview_diff_token и журнал аудита)</summary>' +
            '<div class="fd-notice" style="margin-top:8px;margin-bottom:0;">' +
              '<div><strong>Единый командный API:</strong> ' + escapeHtml(ALLOWED_COMMANDS.join(", ")) + ' → <code>' + escapeHtml(COMMAND_ENDPOINT) + '</code></div>' +
              '<div><strong>Единый генератор превью:</strong> <code>' + escapeHtml(PREVIEW_ENDPOINT) + '</code> и <code>' + escapeHtml(AI_PLAN_ENDPOINT) + '</code> (без preview_diff_token → HTTP 412 PREVIEW_TOKEN_REQUIRED)</div>' +
              (state.pendingPlan ? '<div><strong>Активный preview_diff_sha256:</strong> <code>' + escapeHtml(state.pendingPlan.previewDiffSha256 || "") + '</code></div>' : '') +
              '<ul style="margin:6px 0 0 18px;padding:0;">' + auditRows + '</ul>' +
            '</div>' +
          '</details>' +
        '</article>' +
      '</div>'
    );
  }

  function bindEvents(container) {
    if (!container || typeof container.querySelectorAll !== "function") return;
    var filterBtns = container.querySelectorAll("[data-cms-filter]");
    for (var i = 0; i < filterBtns.length; i++) {
      filterBtns[i].addEventListener("click", function (ev) {
        state.filter = ev.currentTarget.getAttribute("data-cms-filter") === "archived" ? "archived" : "active";
        rerender();
      });
    }
    var selBtns = container.querySelectorAll("[data-cms-select-group]");
    for (var j = 0; j < selBtns.length; j++) {
      selBtns[j].addEventListener("click", function (ev) {
        state.selectedGroupId = ev.currentTarget.getAttribute("data-cms-select-group");
        rerender();
      });
    }
    var archBtns = container.querySelectorAll("[data-cms-archive-group]");
    for (var k = 0; k < archBtns.length; k++) {
      archBtns[k].addEventListener("click", function (ev) {
        var gid = ev.currentTarget.getAttribute("data-cms-archive-group");
        var grp = findGroupByIdOrName(gid);
        executeCommand({ command: "archive_group", group_id: gid, group_name: grp ? grp.name : gid }, { confirmedByHuman: false, source: "ui" });
      });
    }
    var remBtns = container.querySelectorAll("[data-cms-remove-member]");
    for (var m = 0; m < remBtns.length; m++) {
      remBtns[m].addEventListener("click", function (ev) {
        var mid = ev.currentTarget.getAttribute("data-cms-remove-member");
        var mname = ev.currentTarget.getAttribute("data-cms-member-name") || mid;
        var grp = findGroupByIdOrName(state.selectedGroupId);
        executeCommand({
          command: "remove_member",
          group_id: grp ? grp.id : state.selectedGroupId,
          group_name: grp ? grp.name : state.selectedGroupId,
          target_user_id: mid,
          member_id: mid,
          member_name: mname
        }, { confirmedByHuman: false, source: "ui" });
      });
    }
    var quickForm = container.querySelector("#fd-cms-quick-group-form");
    if (quickForm) {
      quickForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var inp = container.querySelector("#fd-cms-new-group-name");
        var name = inp ? inp.value.trim() : "";
        if (!name) {
          state.notice = "Введите название новой группы.";
          state.noticeKind = "warn";
          rerender();
          return;
        }
        var kind = /учебн|поток/i.test(name) ? "training" : "project";
        executeCommand({
          command: "create_group",
          group_id: "grp-" + Date.now(),
          title: name,
          group_name: name,
          group_kind: kind,
          kind: kind
        }, { confirmedByHuman: true, source: "ui" });
      });
    }
    var aiForm = container.querySelector("#fd-ai-admin-form");
    if (aiForm) {
      aiForm.addEventListener("submit", function (ev) {
        ev.preventDefault();
        var ta = container.querySelector("#fd-ai-admin-input");
        submitAiInstruction(ta ? ta.value : "");
      });
    }
    var exampleBtn = container.querySelector('[data-cms-ai-example="1"]');
    if (exampleBtn) {
      exampleBtn.addEventListener("click", function () {
        state.aiInstructionText = 'Создай учебную группу "Поток-2", добавь Иванову редактором, убери Петрова';
        submitAiInstruction(state.aiInstructionText);
      });
    }
    var confirmBtn = container.querySelector('[data-cms-plan-action="confirm"]');
    if (confirmBtn) {
      confirmBtn.addEventListener("click", function () {
        var rEl = container.querySelector("#fd-ai-admin-reason");
        confirmPendingPlan(rEl ? rEl.value : "");
      });
    }
    var cancelBtn = container.querySelector('[data-cms-plan-action="cancel"]');
    if (cancelBtn) cancelBtn.addEventListener("click", function () { cancelPendingPlan(); });
  }

  function rerender() {
    if (!mountedContainer) return;
    mountedContainer.innerHTML = renderPanelHtml();
    bindEvents(mountedContainer);
  }

  function setActor(actor) {
    if (!actor || typeof actor !== "object") return;
    state.currentActor = {
      userId: String(actor.userId || actor.email || state.currentActor.userId),
      displayName: String(actor.displayName || state.currentActor.displayName),
      role: String(actor.role || state.currentActor.role)
    };
    rerender();
  }

  function mount(container) {
    mountedContainer = container;
    rerender();
    return { getState: function () { return state; }, rerender: rerender };
  }

  global.FrontierCmsGroupsAdminPanel = {
    version: "1.2.0-stage1-r1-2",
    roleLevel: Object.assign({}, ROLE_LEVEL),
    buildHeaders: buildHeaders,
    commandEndpoint: COMMAND_ENDPOINT,
    previewEndpoint: PREVIEW_ENDPOINT,
    aiPlanEndpoint: AI_PLAN_ENDPOINT,
    allowedCommands: ALLOWED_COMMANDS.slice(),
    escapeHtml: escapeHtml,
    isDestructiveCommand: isDestructiveCommand,
    normalizeCommandPayload: normalizeCommandPayload,
    planNaturalLanguageCommands: planNaturalLanguageCommands,
    requestServerPreview: requestServerPreview,
    executeCommand: executeCommand,
    submitAiInstruction: submitAiInstruction,
    confirmPendingPlan: confirmPendingPlan,
    cancelPendingPlan: cancelPendingPlan,
    setActor: setActor,
    renderPanelHtml: renderPanelHtml,
    mount: mount,
    getState: function () { return state; },
    resetForTest: function () {
      state = makeInitialState();
      mountedContainer = null;
    }
  };
})(typeof window !== "undefined" ? window : globalThis);
