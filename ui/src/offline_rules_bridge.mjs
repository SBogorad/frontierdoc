// Zero-Server rules bridge — все 32 модуля Слоя I, скомпилированные в JavaScript.
// Импорт всех фронтиров фиксирует паритет target=javascript; локальный турникет
// использует чистые функции contract_slop_frontier без сервера и без ПДн.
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

import {
  verify_no_ai_slop_or_boilerplate,
  verify_strict_contract_bounds,
} from "../../build/dev/javascript/frontier_rules/frontier_rules/frontiers/contract_slop_frontier.mjs";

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

function violationCode(verdict) {
  if (!verdict || !verdict[0]) return "";
  const ref = verdict[0].normative;
  return ref && ref.regulation_code ? ref.regulation_code : "";
}

export function verify_local_dispatch(doc) {
  const codes = [];
  const slop = violationCode(verify_no_ai_slop_or_boilerplate(
    String(doc.title || ""), String(doc.body_text || "")
  ));
  if (slop) codes.push(slop);
  const bounds = violationCode(verify_strict_contract_bounds(
    String(doc.doc_id || "LOCAL"), Number(doc.amount_sesterces || 0), 1000000
  ));
  if (bounds) codes.push(bounds);
  return { allowed: codes.length === 0, reason_codes: codes, module_count: loadedFronts.length };
}

if (typeof window !== "undefined") {
  window.__frontierOfflineRules = {
    verify: verify_local_dispatch,
    modules: loadedFronts,
    module_count: loadedFronts.length,
  };
}
