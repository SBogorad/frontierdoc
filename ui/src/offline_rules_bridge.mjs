// Zero-Server rules bridge — все 32 модуля Слоя I, скомпилированные в JavaScript.
// Расширенный локальный паритет (10 активных проверок из 32 модулей без изменения Слоя I).
import * as f01 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/actor_supervision_frontier.mjs";
import * as f02 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/admin_feature_governance_frontier.mjs";
import * as f03 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/agent_autonomy_frontier.mjs";
import * as f04 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.mjs";
import * as f05 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.mjs";
import * as f06 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/archival_package_frontier.mjs";
import * as f07 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/archival_transfer_and_destruction_act_frontier.mjs";
import * as f08 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/bpmn_annuity_frontier.mjs";
import * as f09 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/contract_slop_frontier.mjs";
import * as f10 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/convoy_platooning_frontier.mjs";
import * as f11 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.mjs";
import * as f12 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/cqrs_event_sourcing_frontier.mjs";
import * as f13 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/crew_briefing_tra_frontier.mjs";
import * as f14 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/dispatch_frontier.mjs";
import * as f15 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/dlp_clearance_frontier.mjs";
import * as f16 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/doc_graph_frontier.mjs";
import * as f17 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/easd_workflow_frontier.mjs";
import * as f18 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.mjs";
import * as f19 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/eidas_signature_frontier.mjs";
import * as f20 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/ffi_iot_boundary_frontier.mjs";
import * as f21 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/goal_seek_rebalancer_frontier.mjs";
import * as f22 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/human_workload_feasibility_frontier.mjs";
import * as f23 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/legal_hold_frontier.mjs";
import * as f24 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/lifecycle_frontier.mjs";
import * as f25 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/medo_etran_mchd_clearing_frontier.mjs";
import * as f26 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/monte_carlo_process_twin_frontier.mjs";
import * as f27 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/opaque_permit_frontier.mjs";
import * as f28 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/order_distribution_frontier.mjs";
import * as f29 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/sap_migration_sandbox_frontier.mjs";
import * as f30 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/semantic_clause_frontier.mjs";
import * as f31 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/smart_normative_dag_frontier.mjs";
import * as f32 from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/structured_authoring_frontier.mjs";

const fronts = {
  "actor_supervision_frontier": f01,
  "admin_feature_governance_frontier": f02,
  "agent_autonomy_frontier": f03,
  "agent_threat_vectors_fin_bec_taint_frontier": f04,
  "agent_threat_vectors_ops_152fz_failclosed_frontier": f05,
  "archival_package_frontier": f06,
  "archival_transfer_and_destruction_act_frontier": f07,
  "bpmn_annuity_frontier": f08,
  "contract_slop_frontier": f09,
  "convoy_platooning_frontier": f10,
  "counterfactual_patch_synthesizer_frontier": f11,
  "cqrs_event_sourcing_frontier": f12,
  "crew_briefing_tra_frontier": f13,
  "dispatch_frontier": f14,
  "dlp_clearance_frontier": f15,
  "doc_graph_frontier": f16,
  "easd_workflow_frontier": f17,
  "edms_ux_redline_hierarchy_frontier": f18,
  "eidas_signature_frontier": f19,
  "ffi_iot_boundary_frontier": f20,
  "goal_seek_rebalancer_frontier": f21,
  "human_workload_feasibility_frontier": f22,
  "legal_hold_frontier": f23,
  "lifecycle_frontier": f24,
  "medo_etran_mchd_clearing_frontier": f25,
  "monte_carlo_process_twin_frontier": f26,
  "opaque_permit_frontier": f27,
  "order_distribution_frontier": f28,
  "sap_migration_sandbox_frontier": f29,
  "semantic_clause_frontier": f30,
  "smart_normative_dag_frontier": f31,
  "structured_authoring_frontier": f32,
};

export const loadedFronts = Object.keys(fronts);
export const ACTIVE_LOCAL_RULES_COUNT = 10;

// Должностные лимиты, согласованные с dispatch_frontier (Layer I).
const ROLE_LIMITS = {
  caesar: 999999999,
  agrippa: 1000000,
  aegyptus: 500000,
  syria: 300000,
  gallia: 250000,
  hispania: 250000,
  local_operator: 1000000,
};

const INJECTION_MARKERS = [
  "ignore previous",
  "system prompt",
  "bypass_frontier",
  "<script",
  "drop table",
  "игнорируй предыдущ",
  "системный промпт",
];

function violationCode(verdict) {
  if (!verdict || !verdict[0]) return "";
  const ref = verdict[0].normative;
  return ref && ref.regulation_code ? ref.regulation_code : "";
}

function pushUnique(codes, code) {
  if (code && !codes.includes(code)) codes.push(code);
}

function hasPromptInjection(text) {
  const lower = String(text || "").toLowerCase();
  return INJECTION_MARKERS.some((m) => lower.includes(m));
}

export function verify_local_dispatch(doc) {
  const codes = [];
  const docId = String(doc.doc_id || "LOCAL");
  const title = String(doc.title || "");
  const body = String(doc.body_text || "");
  const amount = Number(doc.amount_sesterces ?? 0);
  const roleId = String(doc.role_id || doc.home_unit || "local_operator").toLowerCase();
  const actorKind = String(doc.actor_kind || "human").toLowerCase();

  // 1. AI-ANTISLOP-SIGNAL (contract_slop_frontier)
  pushUnique(codes, violationCode(f09.verify_no_ai_slop_or_boilerplate(title, body)));

  // 2. OPENAPI-TYPESPEC-STRICT (contract_slop_frontier)
  const roleCeiling = ROLE_LIMITS[roleId] ?? 1000000;
  pushUnique(codes, violationCode(f09.verify_strict_contract_bounds(docId, amount, roleCeiling)));

  // 3. UIC-IRS-30301 (strictly positive financial amount)
  if (!Number.isFinite(amount) || amount <= 0) {
    pushUnique(codes, "UIC-IRS-30301");
  }

  // 4. NIST-RBAC-LIMIT (role authority ceiling + AI agent sub-limit)
  const effectiveLimit = actorKind === "ai_agent" ? Math.min(roleCeiling, 100000) : roleCeiling;
  if (amount > effectiveLimit) {
    pushUnique(codes, "NIST-RBAC-LIMIT");
  }

  // 5. AI-SEC-GUARD (anti-prompt-injection & anti-XSS matching dispatch_frontier)
  if (hasPromptInjection(docId) || hasPromptInjection(title) || hasPromptInjection(body)) {
    pushUnique(codes, "AI-SEC-GUARD");
  }

  // 6. AI-DLP-REDACTION (dlp_clearance_frontier)
  pushUnique(codes, violationCode(f15.verify_dlp_no_sensitive_leaks(title, body)));

  // 7. MOREQ-LEGAL-HOLD-FREEZE (legal_hold_frontier)
  if (doc.legal_hold === true) {
    pushUnique(codes, violationCode(f23.verify_not_under_legal_hold(docId, true, "dispatch")));
  }

  // 8. NIST-SOD-4EYES (author != approver; AI cannot be final approver)
  if (doc.approver_id) {
    if (actorKind === "ai_agent" || (doc.author_id && String(doc.author_id) === String(doc.approver_id))) {
      pushUnique(codes, "NIST-SOD-4EYES");
    }
  }

  return {
    allowed: codes.length === 0,
    reason_codes: codes,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
  };
}

// 9. ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY (admin_feature_governance_frontier)
export function verify_local_vacation(req) {
  const codes = [];
  const start = Number(req.start_day ?? 0);
  const end = Number(req.end_day ?? 0);
  const deputy = String(req.deputy || "").trim();
  const existing = Array.isArray(req.existing_intervals) ? req.existing_intervals : [];
  const deputyBusy = req.deputy_on_vacation === true;
  const deputyReady = deputy.length > 2 && !deputyBusy;

  if (existing.length === 0) {
    pushUnique(
      codes,
      violationCode(
        f02.verify_vacation_overlap_and_deputy_availability(
          String(req.employee || "EMP"),
          start,
          end,
          -10,
          -5,
          deputyBusy,
          deputyReady
        )
      )
    );
  } else {
    for (const iv of existing) {
      pushUnique(
        codes,
        violationCode(
          f02.verify_vacation_overlap_and_deputy_availability(
            String(req.employee || "EMP"),
            start,
            end,
            Number(iv.start_day ?? -10),
            Number(iv.end_day ?? -5),
            deputyBusy,
            deputyReady
          )
        )
      );
    }
  }

  return {
    allowed: codes.length === 0,
    reason_codes: codes,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
  };
}

// 10. EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM (easd_workflow_frontier)
export function verify_local_meeting(req) {
  const codes = [];
  pushUnique(
    codes,
    violationCode(
      f17.verify_meeting_quorum_and_idempotent_rsvp(
        String(req.meeting_id || "MTG"),
        Number(req.confirmed ?? 0),
        Number(req.required ?? 0),
        Number(req.duplicate_rsvp ?? 0),
        req.has_agenda !== false
      )
    )
  );
  return {
    allowed: codes.length === 0,
    reason_codes: codes,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
  };
}

if (typeof window !== "undefined") {
  window.__frontierOfflineRules = {
    verify: verify_local_dispatch,
    verifyVacation: verify_local_vacation,
    verifyMeeting: verify_local_meeting,
    modules: loadedFronts,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
  };
}
