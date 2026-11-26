/* FrontierDoc v59.0.0 — Historical Time Machine Engine (MPS 1885–1913)
 * Clean-Room MIT, zero dependencies, runs in Browser / APK / Node.js.
 * Replays Imperial Ministry of Railways document chains day-by-day across
 * the Table of Ranks (classes II–XIV) comparing historical paper vs FrontierDoc.
 */
(function (root, factory) {
  if (typeof module === "object" && module.exports) {
    module.exports = factory();
  } else {
    root.FrontierMpsTimeMachine = factory();
  }
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";

  function addDaysIso(isoDate, days) {
    const d = new Date(isoDate + "T00:00:00Z");
    d.setUTCDate(d.getUTCDate() + days);
    return d.toISOString().slice(0, 10);
  }

  function indexRoles(corpus) {
    const map = new Map();
    for (const r of (corpus && corpus.hierarchy) || []) {
      map.set(r.role_id, r);
    }
    return map;
  }

  function validateSignatory(roleObj, step) {
    if (!roleObj) {
      return { allowed: false, code: "UNKNOWN_ROLE" };
    }
    if (step.legal_act && !roleObj.can_sign_legal) {
      return { allowed: false, code: "SIGNATORY_NOT_HUMAN" };
    }
    if (step.legal_act && roleObj.tabel_class > step.required_min_class) {
      return { allowed: false, code: "INSUFFICIENT_TABEL_RANK" };
    }
    return { allowed: true, code: "OK" };
  }

  function simulateChain(corpus, chain, mode) {
    const roles = indexRoles(corpus);
    let elapsedDays = 0;
    const timeline = [];
    let assistantOffloadedSteps = 0;

    for (const step of chain.steps) {
      const signerRoleId = mode === "frontierdoc_assisted" && !step.legal_act ? "ai_assistant" : step.to_role;
      const signer = roles.get(signerRoleId);
      const auth = validateSignatory(signer, step);
      if (!auth.allowed) {
        return {
          chain_id: chain.chain_id,
          mode,
          status: "BLOCKED",
          reason_code: auth.code,
          failed_step: step.step
        };
      }
      if (signerRoleId === "ai_assistant") {
        assistantOffloadedSteps += 1;
      }
      const dur = mode === "frontierdoc_assisted" ? step.assisted_days : step.paper_days;
      const startDate = addDaysIso(chain.start_date, elapsedDays);
      elapsedDays += dur;
      const endDate = addDaysIso(chain.start_date, elapsedDays);
      timeline.push({
        step: step.step,
        doc_kind: step.doc_kind,
        from_role: step.from_role,
        signer_role: signerRoleId,
        tabel_class: signer.tabel_class,
        legal_act: step.legal_act,
        nav: step.nav,
        days: dur,
        start_date: startDate,
        end_date: endDate
      });
    }

    return {
      chain_id: chain.chain_id,
      title: chain.title,
      mode,
      status: "COMPLETED",
      sla_days: chain.sla_days,
      total_days: elapsedDays,
      overdue_days: Math.max(0, elapsedDays - chain.sla_days),
      assistant_offloaded_steps: assistantOffloadedSteps,
      timeline
    };
  }

  function runComparison(corpus) {
    const paperResults = [];
    const assistedResults = [];
    let totalPaperDays = 0;
    let totalAssistedDays = 0;
    let paperOverdueChains = 0;
    let assistedOverdueChains = 0;

    for (const ch of (corpus && corpus.chains) || []) {
      const p = simulateChain(corpus, ch, "historical_paper");
      const a = simulateChain(corpus, ch, "frontierdoc_assisted");
      paperResults.push(p);
      assistedResults.push(a);
      totalPaperDays += p.total_days || 0;
      totalAssistedDays += a.total_days || 0;
      if (p.overdue_days > 0) paperOverdueChains += 1;
      if (a.overdue_days > 0) assistedOverdueChains += 1;
    }

    const speedup = totalAssistedDays > 0 ? Math.round((totalPaperDays / totalAssistedDays) * 100) / 100 : 0;
    return {
      corpus_id: corpus.corpus_id,
      chains_count: (corpus.chains || []).length,
      total_paper_days: totalPaperDays,
      total_assisted_days: totalAssistedDays,
      saved_days: totalPaperDays - totalAssistedDays,
      speedup_factor: speedup,
      paper_overdue_chains: paperOverdueChains,
      assisted_overdue_chains: assistedOverdueChains,
      paper: paperResults,
      assisted: assistedResults
    };
  }

  return {
    validateSignatory,
    simulateChain,
    runComparison
  };
});
