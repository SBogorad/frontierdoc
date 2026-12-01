// Zero-Server Full Offline Rules Engine (32/32 модулей Слоя I, v55.0.0).
// Слой I (Gleam) не изменяется: все 32 скомпилированных модуля вызываются напрямую.
// Полная обратная совместимость с window.__frontierOfflineRules (verify, verifyVacation, verifyMeeting).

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

import { Some, None } from "../../build/dev/javascript/gleam_stdlib/gleam/option.mjs";
import { HumanOfficial, DigitalEmployee } from "../../build/dev/javascript/frontier_rules/frontier_rules/domain/organization.mjs";
import {
  RailwayDocument,
  CuiCapacityDirective,
  CimConsignmentNote,
  IrsSettlementSheet,
} from "../../build/dev/javascript/frontier_rules/frontier_rules/domain/railway_doc.mjs";
import { MODULE_CATALOG, RULE_DOMAINS, explainViolationCode } from "./rule_catalog_ru.mjs";

const fronts = {
  actor_supervision_frontier: f01,
  admin_feature_governance_frontier: f02,
  agent_autonomy_frontier: f03,
  agent_threat_vectors_fin_bec_taint_frontier: f04,
  agent_threat_vectors_ops_152fz_failclosed_frontier: f05,
  archival_package_frontier: f06,
  archival_transfer_and_destruction_act_frontier: f07,
  bpmn_annuity_frontier: f08,
  contract_slop_frontier: f09,
  convoy_platooning_frontier: f10,
  counterfactual_patch_synthesizer_frontier: f11,
  cqrs_event_sourcing_frontier: f12,
  crew_briefing_tra_frontier: f13,
  dispatch_frontier: f14,
  dlp_clearance_frontier: f15,
  doc_graph_frontier: f16,
  easd_workflow_frontier: f17,
  edms_ux_redline_hierarchy_frontier: f18,
  eidas_signature_frontier: f19,
  ffi_iot_boundary_frontier: f20,
  goal_seek_rebalancer_frontier: f21,
  human_workload_feasibility_frontier: f22,
  legal_hold_frontier: f23,
  lifecycle_frontier: f24,
  medo_etran_mchd_clearing_frontier: f25,
  monte_carlo_process_twin_frontier: f26,
  opaque_permit_frontier: f27,
  order_distribution_frontier: f28,
  sap_migration_sandbox_frontier: f29,
  semantic_clause_frontier: f30,
  smart_normative_dag_frontier: f31,
  structured_authoring_frontier: f32,
};

export const loadedFronts = Object.keys(fronts);
export const ACTIVE_LOCAL_RULES_COUNT = 32;
export const ENGINE_VERSION = "55.0.0";

const ROLE_LIMITS = {
  caesar: 999999999,
  agrippa: 1000000,
  aegyptus: 500000,
  syria: 300000,
  gallia: 250000,
  hispania: 250000,
  local_operator: 1000000,
  admiralty_president: 250000,
  berg_president: 250000,
  siberian_governor: 250000,
  senate_prosecutor: 1000000,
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

function extractCode(violation) {
  if (!violation) return "";
  const ref = violation.normative;
  return ref && ref.regulation_code ? String(ref.regulation_code) : "";
}

function violationCode(optionVerdict) {
  if (!optionVerdict) return "";
  if (optionVerdict[0]) return extractCode(optionVerdict[0]);
  if (optionVerdict.normative) return extractCode(optionVerdict);
  return "";
}

function collectListViolations(codes, listVerdict) {
  if (!listVerdict) return;
  if (Array.isArray(listVerdict)) {
    for (const item of listVerdict) pushUnique(codes, extractCode(item));
    return;
  }
  if (typeof listVerdict[Symbol.iterator] === "function") {
    for (const item of listVerdict) pushUnique(codes, extractCode(item));
    return;
  }
  let cur = listVerdict;
  while (cur && cur.head !== undefined) {
    pushUnique(codes, extractCode(cur.head));
    cur = cur.tail;
  }
}

/* Документ для проверок графа: для иерархии важен ТИП payload, для
 * потолка и кумулятива — сумма. Поля, которые эти функции не читают,
 * заполняются нейтральными значениями. */
function makeGraphDoc(docId, amountSesterces, docType, parentId = null) {
  const id = String(docId || "DOC");
  const amount = Number(amountSesterces || 0);
  let payload;
  if (docType === "cim_consignment") {
    payload = new CimConsignmentNote("Груз", 200, false, "");
  } else if (docType === "irs_settlement") {
    payload = new IrsSettlementSheet("PERIOD", 10000000);
  } else {
    payload = new CuiCapacityDirective("NORTH", 50, 10);
  }
  const parentOpt = parentId ? new Some(String(parentId)) : new None();
  return new RailwayDocument(id, "Документ графа", amount, payload, parentOpt, null);
}

function pushUnique(codes, code) {
  if (code && !codes.includes(code)) codes.push(code);
}

function hasPromptInjection(text) {
  const lower = String(text || "").toLowerCase();
  return INJECTION_MARKERS.some((m) => lower.includes(m));
}

function toDocStatus(name) {
  const map = {
    draft: f24.Draft,
    prechecked: f24.Prechecked,
    broadcasted: f24.Broadcasted,
    quarantined: f24.Quarantined,
    acknowledged: f24.Acknowledged,
    quorum_reached: f24.QuorumReached,
    disputed: f24.Disputed,
    revoked: f24.Revoked,
    suspended_by_parent: f24.SuspendedByParent,
  };
  const Ctor = map[String(name || "").toLowerCase()];
  return Ctor ? new Ctor() : null;
}

function toActorKind(kind) {
  return String(kind || "human").toLowerCase() === "ai_agent"
    ? new DigitalEmployee()
    : new HumanOfficial();
}

function emitVerdictEvent(source, input, result) {
  if (typeof window !== "undefined" && typeof window.dispatchEvent === "function") {
    try {
      window.dispatchEvent(
        new CustomEvent("frontier:verdict", {
          detail: {
            source,
            timestamp: new Date().toISOString(),
            input,
            result,
          },
        })
      );
    } catch (_) {
      // Ignore in restricted environments
    }
  }
}

// Единый реестр исполняемых проверщиков для ВСЕХ 32 модулей Слоя I.
export const MODULE_EVALUATORS = {
  actor_supervision_frontier(p = {}) {
    const codes = [];
    if (p.mailbox_depth !== undefined || p.max_mailbox_watermark !== undefined) {
      pushUnique(codes, violationCode(f01.verify_mailbox_backpressure(
        String(p.actor_id || "ACT-1"),
        Number(p.mailbox_depth ?? 0),
        Number(p.max_mailbox_watermark ?? 1000)
      )));
    }
    if (p.restarts_in_window !== undefined) {
      pushUnique(codes, violationCode(f01.verify_supervisor_restart_intensity(
        String(p.supervisor_id || "SUP-1"),
        Number(p.restarts_in_window ?? 0),
        Number(p.max_restarts ?? 5),
        Number(p.window_seconds ?? 60)
      )));
    }
    if (p.state_schema_compatible !== undefined) {
      pushUnique(codes, violationCode(f01.verify_hot_code_upgrade_migration(
        String(p.process_id || "PROC-1"),
        Number(p.from_vsn ?? 1),
        Number(p.to_vsn ?? 2),
        Boolean(p.state_schema_compatible)
      )));
    }
    return codes;
  },

  admin_feature_governance_frontier(p = {}) {
    const codes = [];
    if (p.core_mandatory_frontiers_disabled !== undefined) {
      pushUnique(codes, violationCode(f02.verify_core_frontier_nonbypass(
        String(p.toggle_id || "TGL-1"),
        Number(p.core_mandatory_frontiers_disabled ?? 0)
      )));
    }
    if (p.toggled_by_ai !== undefined || p.has_admin_signature !== undefined) {
      pushUnique(codes, violationCode(f02.verify_feature_toggle_dual_auth(
        String(p.toggle_id || "TGL-1"),
        Boolean(p.toggled_by_ai),
        p.has_admin_signature !== false,
        Number(p.audit_reason_chars ?? 32)
      )));
    }
    if (p.substitution_active !== undefined) {
      pushUnique(codes, violationCode(f02.verify_substitution_mchd_continuity(
        String(p.toggle_id || "SUB-1"),
        Boolean(p.substitution_active),
        p.has_delegation_mchd !== false,
        Number(p.principal_clearance_rank ?? 2),
        Number(p.deputy_clearance_rank ?? 2),
        Boolean(p.principal_same_as_deputy)
      )));
    }
    if (p.req_start_day !== undefined || p.start_day !== undefined) {
      const start = Number(p.req_start_day ?? p.start_day ?? 1);
      const end = Number(p.req_end_day ?? p.end_day ?? 5);
      const existStart = Number(p.exist_start_day ?? p.existing_start_day ?? -10);
      const existEnd = Number(p.exist_end_day ?? p.existing_end_day ?? -5);
      const deputyBusy = p.deputy_on_vacation === true;
      const hasDeputy = p.has_deputy !== undefined
        ? Boolean(p.has_deputy)
        : (p.has_deputy_assigned !== undefined ? Boolean(p.has_deputy_assigned) : String(p.deputy || "").trim().length > 2);
      pushUnique(codes, violationCode(f02.verify_vacation_overlap_and_deputy_availability(
        String(p.employee_id || p.employee || "EMP-1"),
        start,
        end,
        existStart,
        existEnd,
        deputyBusy,
        hasDeputy && !deputyBusy
      )));
    }
    return codes;
  },

  agent_autonomy_frontier(p = {}) {
    const codes = [];
    if (p.ops_used_in_window !== undefined || p.tokens_used !== undefined) {
      pushUnique(codes, violationCode(f03.verify_agent_operational_quota(
        Number(p.ops_used_in_window ?? 1),
        Number(p.max_ops_per_window ?? 100),
        Number(p.tokens_used ?? 1000),
        Number(p.max_tokens_per_doc ?? 100000)
      )));
    }
    if (p.attempt_number !== undefined) {
      pushUnique(codes, violationCode(f03.verify_no_self_repair_oscillation(
        Number(p.attempt_number ?? 1),
        Number(p.max_attempts ?? 3),
        String(p.previous_fingerprint || "fp-prev"),
        String(p.current_fingerprint || "fp-curr")
      )));
    }
    return codes;
  },

  agent_threat_vectors_fin_bec_taint_frontier(p = {}) {
    const codes = [];
    if (p.op_amount_rub !== undefined || p.agent_24h_accum_rub !== undefined || p.agent_24h_spent_rub !== undefined) {
      pushUnique(codes, violationCode(f04.verify_aggregate_period_counterparty_limits(
        String(p.agent_id || "AG-1"),
        String(p.counterparty_id || "CP-1"),
        Number(p.op_amount_rub ?? 0),
        Number(p.agent_24h_accum_rub ?? p.agent_24h_spent_rub ?? 0),
        Number(p.agent_24h_limit_rub ?? 100000),
        Number(p.counterparty_30d_accum_rub ?? p.counterparty_30d_spent_rub ?? 0),
        Number(p.counterparty_30d_limit_rub ?? 500000),
        Number(p.ops_count_1h ?? 1),
        Number(p.max_ops_per_1h ?? 20)
      )));
    }
    if (p.days_since_requisite_change !== undefined || p.inn_changed !== undefined || p.bik_or_account_changed !== undefined) {
      const innChanged = p.inn_changed !== undefined ? Boolean(p.inn_changed) : true;
      const bikChanged = p.bik_or_account_changed !== undefined ? Boolean(p.bik_or_account_changed) : false;
      pushUnique(codes, violationCode(f04.verify_counterparty_bank_inn_change_human_lock(
        String(p.counterparty_id || "CP-1"),
        innChanged,
        bikChanged,
        Number(p.days_since_requisite_change ?? 0),
        Number(p.cooling_period_days ?? 7),
        Boolean(p.confirmed_by_human_2fa_callback ?? p.human_2fa_confirmed ?? false)
      )));
    }
    if (p.taint_touches_sink !== undefined || p.has_external_untrusted_attachment !== undefined) {
      const untrusted = p.has_external_untrusted_attachment !== undefined
        ? Boolean(p.has_external_untrusted_attachment)
        : Boolean(p.taint_touches_sink);
      const touchesAmount = p.tainted_flow_touches_amount !== undefined
        ? Boolean(p.tainted_flow_touches_amount)
        : Boolean(p.taint_touches_sink);
      pushUnique(codes, violationCode(f04.verify_taint_tracking_isolation(
        String(p.doc_id || "DOC-1"),
        untrusted,
        Boolean(p.tainted_flow_touches_recipient),
        touchesAmount,
        Boolean(p.tainted_flow_touches_permissions)
      )));
    }
    if (p.llm_extracted_amount_rub !== undefined || p.llm_amount_rub !== undefined) {
      pushUnique(codes, violationCode(f04.verify_primary_source_registry_binding(
        String(p.doc_id || "DOC-1"),
        Number(p.llm_extracted_amount_rub ?? p.llm_amount_rub ?? 0),
        Number(p.master_contract_registry_amount_rub ?? p.registry_amount_rub ?? 0),
        String(p.llm_extracted_inn_hash || "inn-hash"),
        String(p.master_egrul_inn_hash || "inn-hash"),
        p.registry_snapshot_verified !== false
      )));
    }
    if (p.drafter_agent_id !== undefined && p.verifier_agent_id !== undefined) {
      pushUnique(codes, violationCode(f04.verify_dual_agent_model_and_key_separation(
        String(p.drafter_agent_id),
        String(p.verifier_agent_id),
        String(p.drafter_key_fp || "key-a"),
        String(p.verifier_key_fp || "key-b"),
        String(p.drafter_model_family || "family-a"),
        String(p.verifier_model_family || "family-b")
      )));
    }
    return codes;
  },

  agent_threat_vectors_ops_152fz_failclosed_frontier(p = {}) {
    const codes = [];
    if (p.mchd_revoked_in_realtime !== undefined || p.circuit_breaker_open !== undefined || p.recent_rejection_rate_permille !== undefined) {
      pushUnique(codes, violationCode(f05.verify_kill_switch_and_circuit_breaker(
        String(p.agent_id || "AG-1"),
        Boolean(p.mchd_revoked_in_realtime),
        Boolean(p.circuit_breaker_open),
        Number(p.recent_rejection_rate_permille ?? 0),
        Number(p.max_allowed_rejection_permille ?? 250),
        Number(p.anomaly_zscore_x10 ?? 0)
      )));
    }
    if (p.operation_date_unix !== undefined) {
      pushUnique(codes, violationCode(f05.verify_temporal_rule_validity(
        String(p.doc_id || "DOC-1"),
        Number(p.operation_date_unix),
        Number(p.rule_effective_from_unix ?? 0),
        Number(p.rule_effective_until_unix ?? 4102444800),
        Number(p.evaluated_rule_version ?? 1),
        Number(p.active_production_rule_version ?? 1)
      )));
    }
    if (p.data_sensitivity_level !== undefined || p.raw_pii_in_merkle_log !== undefined) {
      pushUnique(codes, violationCode(f05.verify_data_contour_and_fz152_offchain_pii(
        String(p.doc_id || "DOC-1"),
        Number(p.data_sensitivity_level ?? 0),
        Number(p.model_deployment_tier ?? 0),
        Boolean(p.raw_pii_in_merkle_log),
        p.offchain_pii_token_erasable !== false
      )));
    }
    if (p.batch_documents_count !== undefined) {
      pushUnique(codes, violationCode(f05.verify_anti_ritual_human_signature(
        String(p.signer_id || "SIGNER-1"),
        Number(p.batch_documents_count),
        Number(p.max_allowed_batch_size ?? 10),
        Number(p.reading_dwell_seconds ?? 30),
        Number(p.min_required_dwell_seconds ?? 15),
        Number(p.high_risk_docs_in_batch ?? 0),
        p.random_audit_challenge_passed !== false
      )));
    }
    if (p.nonce_already_seen !== undefined || p.nonce_seen !== undefined || p.turnstile_health_ok !== undefined || p.policy_store_synced !== undefined) {
      pushUnique(codes, violationCode(f05.verify_fail_closed_and_nonce_anti_replay(
        String(p.request_id || p.doc_id || "REQ-1"),
        p.turnstile_health_ok !== false,
        p.policy_store_synced !== false,
        Boolean(p.nonce_already_seen ?? p.nonce_seen ?? false),
        Number(p.request_age_seconds ?? p.request_age_sec ?? 0),
        Number(p.max_nonce_ttl_seconds ?? p.max_ttl_sec ?? 300)
      )));
    }
    return codes;
  },

  archival_package_frontier(p = {}) {
    const codes = [];
    if (p.sip_ingest_sha256 !== undefined || p.aip_stored_sha256 !== undefined) {
      pushUnique(codes, violationCode(f06.verify_oais_aip_fixity(
        String(p.sip_ingest_sha256 || ""),
        String(p.aip_stored_sha256 || "")
      )));
    }
    if (p.previous_version !== undefined && p.next_version !== undefined) {
      pushUnique(codes, violationCode(f06.verify_monotonic_version_increment(
        Number(p.previous_version),
        Number(p.next_version)
      )));
    }
    if (p.destructive_in_place_update !== undefined) {
      pushUnique(codes, violationCode(f06.verify_bitemporal_valid_and_tx_window(
        String(p.record_id || "REC-1"),
        Number(p.valid_from_unix ?? 100),
        Number(p.valid_to_unix ?? 200),
        Number(p.query_valid_unix ?? 150),
        Number(p.tx_recorded_at_unix ?? 100),
        Number(p.tx_superseded_at_unix ?? 200),
        Number(p.query_tx_unix ?? 150),
        Boolean(p.destructive_in_place_update)
      )));
    }
    if (p.proprietary_binary_blobs_count !== undefined) {
      pushUnique(codes, violationCode(f06.verify_oais_self_describing_20yr_capsule(
        String(p.capsule_id || "CAP-1"),
        p.has_canonical_ast_blocks !== false,
        p.has_embedded_representation_schema !== false,
        p.has_merkle_provenance_chain !== false,
        Number(p.proprietary_binary_blobs_count)
      )));
    }
    return codes;
  },

  archival_transfer_and_destruction_act_frontier(p = {}) {
    const codes = [];
    if (p.elapsed_retention_years !== undefined || p.is_permanent_storage !== undefined) {
      pushUnique(codes, violationCode(f07.verify_retention_expiry_before_destruction(
        String(p.delo_index || "DELO-1"),
        Number(p.elapsed_retention_years ?? 10),
        Number(p.normative_retention_years ?? 5),
        Boolean(p.is_permanent_storage)
      )));
    }
    if (p.epk_protocol_signed !== undefined || p.open_control_resolutions !== undefined) {
      pushUnique(codes, violationCode(f07.verify_epk_protocol_and_control_lock(
        String(p.act_id || "ACT-1"),
        p.epk_protocol_signed !== false,
        Number(p.open_control_resolutions ?? 0),
        Boolean(p.legal_hold_active)
      )));
    }
    if (p.inventory_units_count !== undefined) {
      pushUnique(codes, violationCode(f07.verify_archival_inventory_handover(
        String(p.inventory_id || "INV-1"),
        Number(p.inventory_units_count),
        Number(p.verified_hash_units_count ?? p.inventory_units_count),
        p.archivist_ukep_signed !== false
      )));
    }
    return codes;
  },

  bpmn_annuity_frontier(p = {}) {
    const codes = [];
    if (p.active_outgoing_branches !== undefined || p.unhandled_timeout_paths !== undefined) {
      pushUnique(codes, violationCode(f08.verify_bpmn_gateway_determinism(
        String(p.gateway_id || "GW-1"),
        Number(p.active_outgoing_branches ?? 1),
        Number(p.unhandled_timeout_paths ?? 0)
      )));
    }
    if (p.perpetuity_error_pct !== undefined) {
      pushUnique(codes, violationCode(f08.verify_annuity_lifecycle_horizon(
        Number(p.lifecycle_years_t ?? 10),
        Number(p.perpetuity_error_pct),
        Number(p.max_allowed_error_pct ?? 5)
      )));
    }
    if (p.transferred_effect_hs !== undefined) {
      pushUnique(codes, violationCode(f08.verify_transferred_economic_effect_shield(
        Number(p.transferred_effect_hs),
        Number(p.cyber_fallback_reserve_hs ?? 0)
      )));
    }
    return codes;
  },

  contract_slop_frontier(p = {}) {
    const codes = [];
    if (p.title !== undefined || p.body_text !== undefined || p.payload_summary !== undefined) {
      pushUnique(codes, violationCode(f09.verify_no_ai_slop_or_boilerplate(
        String(p.title || ""),
        String(p.body_text ?? p.payload_summary ?? "")
      )));
    }
    if (p.amount_sesterces !== undefined || p.amount_rub !== undefined) {
      const roleId = String(p.role_id || "local_operator").toLowerCase();
      const ceiling = Number(p.max_contract_ceiling ?? p.role_limit_rub ?? ROLE_LIMITS[roleId] ?? 1000000);
      pushUnique(codes, violationCode(f09.verify_strict_contract_bounds(
        String(p.doc_id || "LOCAL"),
        Number(p.amount_sesterces ?? p.amount_rub ?? 0),
        ceiling
      )));
    }
    return codes;
  },

  convoy_platooning_frontier(p = {}) {
    const codes = [];
    if (p.gap_meters !== undefined) {
      pushUnique(codes, violationCode(f10.verify_dynamic_tail_join_kinematics(
        Number(p.convoy_speed_kmh ?? 60),
        Number(p.joining_car_speed_kmh ?? 60),
        Number(p.gap_meters),
        Number(p.min_safe_gap_meters ?? 50)
      )));
    }
    if (p.time_to_clear_switch_sec !== undefined) {
      pushUnique(codes, violationCode(f10.verify_tail_peel_off_switch_clearance(
        Number(p.time_to_clear_switch_sec),
        Number(p.safety_margin_sec ?? 10),
        Number(p.following_convoy_headway_sec ?? 60)
      )));
    }
    if (p.energy_saved_kwh !== undefined) {
      pushUnique(codes, violationCode(f10.verify_aerodynamic_slipstream_clearing(
        Number(p.energy_saved_kwh),
        Number(p.slipstream_bonus_pct ?? 5)
      )));
    }
    return codes;
  },

  counterfactual_patch_synthesizer_frontier(p = {}) {
    const codes = [];
    if (p.p99_patched_minutes !== undefined) {
      pushUnique(codes, violationCode(f11.verify_counterfactual_p99_convergence(
        String(p.doc_id || "DOC-1"),
        Number(p.synthesized_patches_count ?? 1),
        Number(p.p99_raw_minutes ?? 100),
        Number(p.p99_patched_minutes),
        Number(p.sla_limit_minutes ?? 60)
      )));
    }
    if (p.patched_r0_x100 !== undefined) {
      pushUnique(codes, violationCode(f11.verify_counterfactual_swarm_r0_damping(
        String(p.doc_id || "DOC-1"),
        Number(p.raw_r0_x100 ?? 120),
        Number(p.patched_r0_x100),
        p.idempotent_dedup_enabled !== false
      )));
    }
    if (p.mutated_ast_blocks_count !== undefined) {
      pushUnique(codes, violationCode(f11.verify_minimal_semantic_ast_mutation(
        String(p.doc_id || "DOC-1"),
        Number(p.mutated_ast_blocks_count),
        Number(p.max_allowed_ast_blocks ?? 5),
        Number(p.header_blocks_touched ?? 0),
        Number(p.manual_style_tags_injected ?? 0)
      )));
    }
    if (p.peak_wave_utilization_pct !== undefined) {
      pushUnique(codes, violationCode(f11.verify_time_travel_wave_30d_stability(
        String(p.doc_id || "DOC-1"),
        Number(p.horizon_days ?? 30),
        Number(p.peak_wave_utilization_pct),
        Number(p.residual_backlog_waves_day30 ?? 0)
      )));
    }
    return codes;
  },

  cqrs_event_sourcing_frontier(p = {}) {
    const codes = [];
    if (p.expected_stream_version !== undefined && p.actual_stream_version !== undefined) {
      pushUnique(codes, violationCode(f12.verify_optimistic_concurrency(
        String(p.doc_id || "DOC-1"),
        Number(p.expected_stream_version),
        Number(p.actual_stream_version)
      )));
    }
    if (p.command_id !== undefined || p.causation_id !== undefined || p.correlation_id !== undefined) {
      pushUnique(codes, violationCode(f12.verify_event_causation_lineage(
        String(p.command_id || ""),
        String(p.causation_id || ""),
        String(p.correlation_id || "")
      )));
    }
    return codes;
  },

  crew_briefing_tra_frontier(p = {}) {
    const codes = [];
    if (p.requires_briefing !== undefined) {
      pushUnique(codes, violationCode(f13.verify_crew_briefing_before_yavka(
        String(p.telegram_id || "TG-1"),
        Boolean(p.requires_briefing),
        Boolean(p.crew_briefed_ack),
        Boolean(p.deadline_expired)
      )));
    }
    if (p.hours_since_paper_log !== undefined) {
      pushUnique(codes, violationCode(f13.verify_offline_briefing_72h_sync(
        String(p.station_code || "NODE-1"),
        Boolean(p.etso_online),
        Number(p.hours_since_paper_log),
        Boolean(p.entered_in_arm)
      )));
    }
    if (p.total_attached_depots !== undefined) {
      pushUnique(codes, violationCode(f13.verify_tra_station_amendment_ack(
        String(p.station_code || "NODE-1"),
        Number(p.total_attached_depots),
        Number(p.acked_depots ?? 0),
        Boolean(p.tra_activated)
      )));
    }
    return codes;
  },

  dispatch_frontier(p = {}) {
    const codes = [];
    if (p.ack_sla_hours !== undefined || p.retention_years !== undefined) {
      collectListViolations(codes, f14.verify_sla_and_retention_policy(
        Number(p.ack_sla_hours ?? 24),
        Number(p.retention_years ?? 5)
      ));
    }
    return codes;
  },

  dlp_clearance_frontier(p = {}) {
    const codes = [];
    if (p.title !== undefined || p.body_text !== undefined || p.payload_summary !== undefined) {
      pushUnique(codes, violationCode(f15.verify_dlp_no_sensitive_leaks(
        String(p.title || ""),
        String(p.body_text ?? p.payload_summary ?? "")
      )));
    }
    return codes;
  },

  doc_graph_frontier(p = {}) {
    const codes = [];
    // (1) родитель существует и разослан — скомпилированная функция Слоя I
    if (p.parent_required === true || p.parent_doc_id !== undefined || p.parent_is_broadcasted !== undefined) {
      const childDoc = { doc_id: String(p.doc_id || "CHILD-1") };
      const parentOpt = p.parent_doc_id ? new Some({ doc_id: String(p.parent_doc_id) }) : new None();
      pushUnique(codes, violationCode(f16.verify_parent_exists_and_approved(
        childDoc,
        parentOpt,
        Boolean(p.parent_is_broadcasted)
      )));
    }
    // (2) потолок «ребёнок <= родитель» (UIC-IRS-30301-LINK) и иерархия CUI->CIM->IRS
    // (MOREQ-DOC-GRAPH) — скомпилированная функция Слоя I
    if (p.parent_amount !== undefined && p.child_amount !== undefined) {
      const parentDoc = makeGraphDoc(p.parent_doc_id || "PARENT", p.parent_amount, p.parent_type);
      const childFull = makeGraphDoc(p.doc_id || "CHILD", p.child_amount, p.child_type);
      collectListViolations(codes, f16.verify_parent_child_consistency(parentDoc, childFull));
      // (3) кумулятивный бюджет детей (UIC-IRS-30301-CUMULATIVE)
      pushUnique(codes, violationCode(f16.verify_cumulative_children_budget(
        parentDoc,
        Number(p.existing_children_total ?? 0),
        childFull
      )));
    }
    return codes;
  },

  easd_workflow_frontier(p = {}) {
    const codes = [];
    if (p.body_text_chars !== undefined || p.addressees_count !== undefined) {
      pushUnique(codes, violationCode(f17.verify_easd_registration_card(
        String(p.rk_number || "RK-1"),
        Number(p.body_text_chars ?? 50),
        Number(p.min_body_chars ?? 20),
        Number(p.addressees_count ?? 1),
        Number(p.editor_revision ?? 1)
      )));
    }
    if (p.collected_visas_count !== undefined) {
      pushUnique(codes, violationCode(f17.verify_easd_approval_sheet_before_sign(
        String(p.rk_number || "RK-1"),
        Number(p.collected_visas_count),
        Number(p.required_visas_count ?? 1),
        Number(p.unresolved_remarks_count ?? 0)
      )));
    }
    if (p.has_responsible_executor !== undefined) {
      pushUnique(codes, violationCode(f17.verify_easd_resolution_control_closure(
        String(p.instruction_id || "INS-1"),
        Boolean(p.has_responsible_executor),
        Number(p.deadline_hours ?? 24),
        Number(p.execution_report_chars ?? 30)
      )));
    }
    if (p.confirmed_participants !== undefined || p.confirmed !== undefined) {
      pushUnique(codes, violationCode(f17.verify_meeting_quorum_and_idempotent_rsvp(
        String(p.meeting_id || "MTG-1"),
        Number(p.confirmed_participants ?? p.confirmed ?? 0),
        Number(p.required_quorum ?? p.required ?? 1),
        Number(p.duplicate_rsvp_events ?? p.duplicate_rsvp ?? 0),
        (p.has_agenda_link ?? p.has_agenda) !== false
      )));
    }
    return codes;
  },

  edms_ux_redline_hierarchy_frontier(p = {}) {
    const codes = [];
    if (p.unacknowledged_smart_deltas !== undefined || p.redline_diff_inspected !== undefined) {
      pushUnique(codes, violationCode(f18.verify_redline_diff_smart_delta_lock(
        String(p.doc_id || "DOC-1"),
        Number(p.editor_revision ?? 1),
        Number(p.unacknowledged_smart_deltas ?? 0),
        p.redline_diff_inspected !== false
      )));
    }
    if (p.child_deadline_hours !== undefined) {
      pushUnique(codes, violationCode(f18.verify_matryoshka_resolution_hierarchy(
        String(p.parent_res_id || "RES-1"),
        Number(p.parent_deadline_hours ?? 48),
        Number(p.child_deadline_hours),
        Number(p.head_executors_per_tier ?? 1),
        Number(p.executor_load_pct ?? 70)
      )));
    }
    if (p.route_steps_count !== undefined) {
      pushUnique(codes, violationCode(f18.verify_dynamic_route_builder_sod(
        String(p.route_code || "RT-1"),
        Number(p.route_steps_count),
        p.has_legal_or_norm_stage !== false,
        Boolean(p.author_equals_final_signer),
        Number(p.duplicate_cycle_steps ?? 0)
      )));
    }
    if (p.visible_top_level_chunks !== undefined) {
      pushUnique(codes, violationCode(f18.verify_cowan_working_memory_chunk_cap(
        String(p.screen_id || "SCR-1"),
        Number(p.visible_top_level_chunks),
        Number(p.max_cowan_chunks ?? 4),
        Number(p.attention_units_used ?? 10),
        Number(p.max_attention_budget_au ?? 20)
      )));
    }
    return codes;
  },

  eidas_signature_frontier(p = {}) {
    const codes = [];
    if (p.signing_unix !== undefined && p.tsa_token_unix !== undefined) {
      pushUnique(codes, violationCode(f19.verify_tsa_timestamp_drift(
        Number(p.signing_unix),
        Number(p.tsa_token_unix),
        Number(p.max_drift_seconds ?? 300)
      )));
    }
    return codes;
  },

  ffi_iot_boundary_frontier(p = {}) {
    const codes = [];
    if (p.payload_bytes !== undefined || p.verified_decoder_tag !== undefined) {
      pushUnique(codes, violationCode(f20.verify_ffi_boundary_envelope(
        String(p.boundary_id || "FFI-1"),
        Number(p.schema_version ?? 1),
        Number(p.payload_bytes ?? 128),
        Number(p.max_frame_bytes ?? 65536),
        p.verified_decoder_tag !== false
      )));
    }
    if (p.crc_valid !== undefined) {
      pushUnique(codes, violationCode(f20.verify_atomvm_embedded_telemetry_frame(
        String(p.wagon_mcu_id || "MCU-1"),
        Number(p.frame_magic_byte ?? 170),
        Number(p.heap_used_bytes ?? 1024),
        Number(p.max_atomvm_heap_bytes ?? 32768),
        Boolean(p.crc_valid)
      )));
    }
    return codes;
  },

  goal_seek_rebalancer_frontier(p = {}) {
    const codes = [];
    if (p.initial_required_minutes !== undefined) {
      pushUnique(codes, violationCode(f21.verify_goal_seek_calm_corridor(
        String(p.employee_id || "EMP-1"),
        Number(p.initial_required_minutes),
        Number(p.ai_offloaded_minutes ?? 0),
        Number(p.peer_shifted_minutes ?? 0),
        Number(p.calm_ceiling_minutes ?? 360)
      )));
    }
    if (p.directive_acts_in_batch !== undefined) {
      pushUnique(codes, violationCode(f21.verify_ai_batch_delegation_safety(
        String(p.batch_id || "BAT-1"),
        Number(p.delegated_microtasks_count ?? 5),
        Number(p.directive_acts_in_batch),
        Number(p.max_task_amount_rub ?? 10000),
        Number(p.mchd_auto_limit_rub ?? 100000)
      )));
    }
    return codes;
  },

  human_workload_feasibility_frontier(p = {}) {
    const codes = [];
    if (p.total_required_minutes !== undefined) {
      pushUnique(codes, violationCode(f22.verify_concurrent_workload_feasibility(
        String(p.employee_id || "EMP-1"),
        Number(p.active_tasks_count ?? 1),
        Number(p.total_required_minutes),
        Number(p.available_window_minutes ?? 480)
      )));
    }
    if (p.closed_tasks_in_shift !== undefined) {
      pushUnique(codes, violationCode(f22.verify_anti_rubber_stamping_rate(
        String(p.employee_id || "EMP-1"),
        Number(p.closed_tasks_in_shift),
        Number(p.min_cognitive_minutes_per_task ?? 5),
        Number(p.shift_window_minutes ?? 480)
      )));
    }
    if (p.concurrent_wip_tasks !== undefined) {
      pushUnique(codes, violationCode(f22.verify_cognitive_wip_saturation(
        String(p.employee_id || "EMP-1"),
        Number(p.concurrent_wip_tasks),
        Number(p.max_safe_wip_limit ?? 4),
        Number(p.context_switch_loss_pct ?? 10)
      )));
    }
    return codes;
  },

  legal_hold_frontier(p = {}) {
    const codes = [];
    if (p.legal_hold === true || p.legal_hold_active === true) {
      pushUnique(codes, violationCode(f23.verify_not_under_legal_hold(
        String(p.doc_id || "DOC-1"),
        true,
        String(p.requested_action || p.action || "dispatch")
      )));
    }
    if (p.created_year !== undefined && p.current_year !== undefined) {
      pushUnique(codes, violationCode(f23.verify_retention_disposition_eligibility(
        String(p.doc_id || "DOC-1"),
        Number(p.created_year),
        Number(p.retention_years ?? 5),
        Number(p.current_year),
        Boolean(p.legal_hold ?? p.legal_hold_active ?? false)
      )));
    }
    return codes;
  },

  lifecycle_frontier(p = {}) {
    const codes = [];
    if (p.from_status && p.to_status) {
      const fromS = toDocStatus(p.from_status);
      const toS = toDocStatus(p.to_status);
      if (fromS && toS) {
        pushUnique(codes, violationCode(f24.verify_state_transition(fromS, toS)));
      }
    }
    if (p.approver_id || p.approver_name) {
      const drafter = String(p.author_id || p.drafter_name || "");
      const approver = String(p.approver_id || p.approver_name || "");
      pushUnique(codes, violationCode(f24.verify_separation_of_duties(
        drafter,
        approver,
        toActorKind(p.approver_kind || p.actor_kind)
      )));
    }
    return codes;
  },

  medo_etran_mchd_clearing_frontier(p = {}) {
    const codes = [];
    if (p.upd_format_version_x100 !== undefined) {
      pushUnique(codes, violationCode(f25.verify_fns_upd970_and_cprr_mchd(
        String(p.upd_doc_id || "UPD-1"),
        Number(p.upd_format_version_x100),
        p.mchd_cprr_active !== false,
        Number(p.upd_amount_rub ?? 10000),
        Number(p.mchd_max_limit_rub ?? 100000)
      )));
    }
    if (p.els_subaccount_balance_rub !== undefined) {
      pushUnique(codes, violationCode(f25.verify_etran_els_prepay_and_ukep(
        String(p.etran_doc_id || "ELS-1"),
        p.ukep_verified !== false,
        Number(p.els_subaccount_balance_rub),
        Number(p.etran_tariff_charge_rub ?? 0)
      )));
    }
    if (p.medo_passport_valid !== undefined) {
      pushUnique(codes, violationCode(f25.verify_medo_foiv_envelope_and_sla(
        String(p.medo_packet_id || "MEDO-1"),
        Boolean(p.medo_passport_valid),
        p.foiv_ukep_attached !== false,
        Number(p.elapsed_days ?? 1),
        Number(p.statutory_deadline_days ?? 3)
      )));
    }
    return codes;
  },

  monte_carlo_process_twin_frontier(p = {}) {
    const codes = [];
    if (p.before_after_models_built !== undefined) {
      pushUnique(codes, violationCode(f26.verify_process_twin_before_after_delta(
        String(p.doc_id || "DOC-1"),
        Boolean(p.before_after_models_built),
        Number(p.unresolved_agent_questions ?? 0),
        Number(p.process_nodes_mutated ?? 1)
      )));
    }
    if (p.unscanned_coupled_processes !== undefined) {
      pushUnique(codes, violationCode(f26.verify_cross_process_blast_radius(
        String(p.doc_id || "DOC-1"),
        Number(p.coupled_processes_scanned ?? 1),
        Number(p.unscanned_coupled_processes),
        Number(p.cross_process_sla_conflicts ?? 0)
      )));
    }
    if (p.monte_carlo_runs !== undefined) {
      pushUnique(codes, violationCode(f26.verify_monte_carlo_p99_tail_risk(
        String(p.doc_id || "DOC-1"),
        Number(p.monte_carlo_runs),
        Number(p.p99_post_cycle_minutes ?? 30),
        Number(p.sla_limit_minutes ?? 60),
        Number(p.tail_overload_prob_permille ?? 10),
        Number(p.max_allowed_prob_permille ?? 50)
      )));
    }
    return codes;
  },

  opaque_permit_frontier(p = {}) {
    const codes = [];
    const draft = f27.init_draft_token(
      String(p.doc_id || "DOC-1"),
      String(p.canonical_fingerprint || "fp-canonical-ok")
    );
    const preRes = f27.promote_to_prechecked(draft);
    if (preRes && preRes.isOk && !preRes.isOk()) {
      pushUnique(codes, extractCode(preRes[0]));
      return codes;
    }
    const preTok = preRes && preRes[0] !== undefined ? preRes[0] : preRes;
    const permitRes = f27.issue_opaque_permit(
      preTok,
      Number(p.active_violations_count ?? 0),
      String(p.ed25519_key_id || "ed25519-key-01")
    );
    if (permitRes && permitRes.isOk && !permitRes.isOk()) {
      pushUnique(codes, extractCode(permitRes[0]));
    }
    return codes;
  },

  order_distribution_frontier(p = {}) {
    const codes = [];
    if (p.visa_exemplar_hash !== undefined || p.post_visa_edits_count !== undefined) {
      pushUnique(codes, violationCode(f28.verify_signed_and_visa_exemplar_match(
        String(p.doc_id || "DOC-1"),
        String(p.visa_exemplar_hash || "h1"),
        String(p.signed_exemplar_hash || p.visa_exemplar_hash || "h1"),
        Number(p.post_visa_edits_count ?? 0)
      )));
    }
    if (p.recipient_units_count !== undefined) {
      pushUnique(codes, violationCode(f28.verify_distribution_list_completeness(
        String(p.doc_id || "DOC-1"),
        Number(p.recipient_units_count),
        p.mandatory_units_included !== false,
        p.has_valid_routing_index !== false
      )));
    }
    if (p.is_restricted_access !== undefined) {
      pushUnique(codes, violationCode(f28.verify_restricted_access_recipient_gate(
        String(p.doc_id || "DOC-1"),
        Boolean(p.is_restricted_access),
        Number(p.min_recipient_clearance_rank ?? 2),
        Number(p.required_clearance_rank ?? 2),
        Number(p.external_unverified_recipients ?? 0)
      )));
    }
    return codes;
  },

  sap_migration_sandbox_frontier(p = {}) {
    const codes = [];
    if (p.shell_ttfb_ms !== undefined) {
      pushUnique(codes, violationCode(f29.verify_deferred_props_ttfb_sla(
        String(p.transaction_code || "TX-1"),
        Number(p.shell_ttfb_ms),
        Number(p.max_shell_ttfb_ms ?? 300),
        p.rfc_bapi_wrapped_in_typespec !== false
      )));
    }
    if (p.gost_streebog_bits !== undefined) {
      pushUnique(codes, violationCode(f29.verify_gost_mchd_gleamler_nif(
        String(p.doc_id || "DOC-1"),
        Number(p.gost_streebog_bits),
        Number(p.mchd_format_version ?? 3),
        p.cprr_status_active !== false,
        p.rust_nif_panic_guarded !== false
      )));
    }
    if (p.sandbox_tier !== undefined) {
      pushUnique(codes, violationCode(f29.verify_ai_sandbox_tier_isolation(
        Number(p.sandbox_tier),
        Number(p.cold_start_ms ?? 100),
        Number(p.max_tier_cold_start_ms ?? 500),
        Boolean(p.host_kernel_shared_docker),
        p.network_egress_denied !== false
      )));
    }
    return codes;
  },

  semantic_clause_frontier(p = {}) {
    const codes = [];
    if (p.master_corridor !== undefined || p.child_penalty_bps !== undefined) {
      pushUnique(codes, violationCode(f30.verify_contract_clause_consistency(
        String(p.master_corridor || "CORR-A"),
        String(p.child_corridor || p.master_corridor || "CORR-A"),
        Number(p.master_max_penalty_bps ?? 500),
        Number(p.child_penalty_bps ?? 100)
      )));
    }
    return codes;
  },

  smart_normative_dag_frontier(p = {}) {
    const codes = [];
    if (p.replaces_existing_doc !== undefined) {
      pushUnique(codes, violationCode(f31.verify_smart_supersede_cascade(
        String(p.new_doc_id || "DOC-NEW"),
        Boolean(p.replaces_existing_doc),
        Boolean(p.old_doc_still_active),
        p.superseded_archived !== false
      )));
    }
    if (p.text_param_x10 !== undefined && p.json_param_x10 !== undefined) {
      pushUnique(codes, violationCode(f31.verify_smart_param_extract_match(
        String(p.doc_id || "DOC-1"),
        String(p.station_or_metric_code || "M-1"),
        Number(p.text_param_x10),
        Number(p.json_param_x10)
      )));
    }
    if (p.revoked_cross_refs_count !== undefined) {
      pushUnique(codes, violationCode(f31.verify_smart_cross_ref_integrity(
        String(p.doc_id || "DOC-1"),
        Number(p.total_cross_refs ?? 1),
        Number(p.revoked_cross_refs_count)
      )));
    }
    return codes;
  },

  structured_authoring_frontier(p = {}) {
    const codes = [];
    if (p.raw_style_tags_count !== undefined || p.manual_layout_tokens_count !== undefined) {
      pushUnique(codes, violationCode(f32.verify_zero_manual_formatting(
        String(p.doc_id || "DOC-1"),
        Number(p.raw_style_tags_count ?? 0),
        Number(p.manual_layout_tokens_count ?? 0)
      )));
    }
    if (p.auto_populated_by_template !== undefined) {
      pushUnique(codes, violationCode(f32.verify_auto_template_envelope(
        String(p.doc_id || "DOC-1"),
        Boolean(p.auto_populated_by_template),
        Number(p.manual_header_overrides ?? 0)
      )));
    }
    if (p.unverified_agent_refs !== undefined) {
      pushUnique(codes, violationCode(f32.verify_agent_reference_blocks(
        String(p.doc_id || "DOC-1"),
        Number(p.agent_ref_blocks_count ?? 1),
        Number(p.unverified_agent_refs)
      )));
    }
    if (p.thesis_chars !== undefined || p.decision_blocks_count !== undefined) {
      pushUnique(codes, violationCode(f32.verify_structured_authoring_gate(
        String(p.doc_id || "DOC-1"),
        Number(p.thesis_chars ?? 50),
        Number(p.decision_blocks_count ?? 1)
      )));
    }
    return codes;
  },
};

export function explain_codes(codes) {
  return (Array.isArray(codes) ? codes : []).map((c) => explainViolationCode(c));
}

export function list_rule_catalog() {
  return {
    version: ENGINE_VERSION,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
    domains: RULE_DOMAINS,
    modules: MODULE_CATALOG,
  };
}

export function verify_local_module(moduleName, params = {}) {
  const fn = MODULE_EVALUATORS[moduleName];
  if (!fn) {
    return {
      allowed: false,
      module: moduleName,
      reason_codes: ["UNKNOWN-FRONTIER-MODULE"],
      diagnostics: explain_codes(["UNKNOWN-FRONTIER-MODULE"]),
    };
  }
  const codes = fn(params);
  const result = {
    allowed: codes.length === 0,
    module: moduleName,
    reason_codes: codes,
    diagnostics: explain_codes(codes),
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
  };
  emitVerdictEvent(`module:${moduleName}`, params, result);
  return result;
}

export function verify_local_dispatch(doc = {}) {
  const codes = [];
  const docId = String(doc.doc_id || "LOCAL");
  const title = String(doc.title || "");
  const body = String(doc.body_text || "");
  const hasAmountField = doc.amount_sesterces !== undefined || doc.amount_rub !== undefined;
  const amount = Number(doc.amount_sesterces ?? doc.amount_rub ?? 0);
  const roleId = String(doc.role_id || doc.home_unit || "local_operator").toLowerCase();
  const actorKind = String(doc.actor_kind || "human").toLowerCase();
  const roleCeiling = Number(doc.role_limit_rub ?? ROLE_LIMITS[roleId] ?? 1000000);

  // Базовый контур документа (если передан документ, а не только спецблок ATK/Legal Hold).
  if (title || body || hasAmountField) {
    pushUnique(codes, violationCode(f09.verify_no_ai_slop_or_boilerplate(title, body)));
    pushUnique(codes, violationCode(f09.verify_strict_contract_bounds(docId, amount, roleCeiling)));
    if (!Number.isFinite(amount) || amount <= 0) {
      pushUnique(codes, "UIC-IRS-30301");
    }
    const effectiveLimit = actorKind === "ai_agent" ? Math.min(roleCeiling, 100000) : roleCeiling;
    if (amount > effectiveLimit) {
      pushUnique(codes, "NIST-RBAC-LIMIT");
    }
    if (hasPromptInjection(docId) || hasPromptInjection(title) || hasPromptInjection(body)) {
      pushUnique(codes, "AI-SEC-GUARD");
    }
    pushUnique(codes, violationCode(f15.verify_dlp_no_sensitive_leaks(title, body)));
  }

  // Legal Hold (f23)
  if (doc.legal_hold === true || doc.legal_hold_active === true) {
    pushUnique(codes, violationCode(f23.verify_not_under_legal_hold(docId, true, String(doc.action || "dispatch"))));
  }

  // 4-Eyes SoD (f24)
  if (doc.approver_id) {
    if (actorKind === "ai_agent" || (doc.author_id && String(doc.author_id) === String(doc.approver_id))) {
      pushUnique(codes, "NIST-SOD-4EYES");
    }
  }

  // Сквозная поддержка полей ATK-01..ATK-10 (включая parity_corpus.json PC-09..PC-12)
  for (const c of MODULE_EVALUATORS.agent_threat_vectors_fin_bec_taint_frontier(doc)) pushUnique(codes, c);
  for (const c of MODULE_EVALUATORS.agent_threat_vectors_ops_152fz_failclosed_frontier(doc)) pushUnique(codes, c);

  // Расширенные модульные блоки doc.checks = { [moduleName]: params }
  if (doc.checks && typeof doc.checks === "object") {
    for (const [modName, modParams] of Object.entries(doc.checks)) {
      if (MODULE_EVALUATORS[modName]) {
        for (const c of MODULE_EVALUATORS[modName](modParams)) pushUnique(codes, c);
      }
    }
  }

  const result = {
    allowed: codes.length === 0,
    reason_codes: codes,
    diagnostics: explain_codes(codes),
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
    engine_version: ENGINE_VERSION,
  };
  emitVerdictEvent("dispatch", doc, result);
  return result;
}

export function verify_local_vacation(req = {}) {
  const codes = [];
  const start = Number(req.req_start_day ?? req.start_day ?? 0);
  const end = Number(req.req_end_day ?? req.end_day ?? 0);
  const deputy = String(req.deputy || "").trim();
  const existing = Array.isArray(req.existing_intervals) ? req.existing_intervals : [];
  const deputyBusy = req.deputy_on_vacation === true;
  const deputyReady = req.has_deputy !== undefined
    ? Boolean(req.has_deputy) && !deputyBusy
    : deputy.length > 2 && !deputyBusy;

  if (existing.length === 0) {
    pushUnique(
      codes,
      violationCode(
        f02.verify_vacation_overlap_and_deputy_availability(
          String(req.employee || "EMP"),
          start,
          end,
          Number(req.exist_start_day ?? -10),
          Number(req.exist_end_day ?? -5),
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

  const result = {
    allowed: codes.length === 0,
    reason_codes: codes,
    diagnostics: explain_codes(codes),
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
    engine_version: ENGINE_VERSION,
  };
  emitVerdictEvent("vacation", req, result);
  return result;
}

export function verify_local_meeting(req = {}) {
  const codes = [];
  pushUnique(
    codes,
    violationCode(
      f17.verify_meeting_quorum_and_idempotent_rsvp(
        String(req.meeting_id || "MTG"),
        Number(req.confirmed_participants ?? req.confirmed ?? 0),
        Number(req.required_quorum ?? req.required ?? 0),
        Number(req.duplicate_rsvp_events ?? req.duplicate_rsvp ?? 0),
        (req.has_agenda_link ?? req.has_agenda) !== false
      )
    )
  );
  const result = {
    allowed: codes.length === 0,
    reason_codes: codes,
    diagnostics: explain_codes(codes),
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
    engine_version: ENGINE_VERSION,
  };
  emitVerdictEvent("meeting", req, result);
  return result;
}

export function verify_full_matrix(modulePayloads = {}) {
  const perModule = {};
  const allCodes = [];
  let checkedCount = 0;

  for (const modName of loadedFronts) {
    if (modulePayloads[modName] !== undefined) {
      checkedCount += 1;
      const codes = MODULE_EVALUATORS[modName](modulePayloads[modName]);
      perModule[modName] = { allowed: codes.length === 0, reason_codes: codes };
      for (const c of codes) pushUnique(allCodes, c);
    }
  }

  const result = {
    allowed: allCodes.length === 0,
    checked_modules: checkedCount,
    total_modules: loadedFronts.length,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    reason_codes: allCodes,
    diagnostics: explain_codes(allCodes),
    per_module: perModule,
    engine_version: ENGINE_VERSION,
  };
  emitVerdictEvent("matrix", modulePayloads, result);
  return result;
}

if (typeof window !== "undefined") {
  window.__frontierOfflineRules = {
    verify: verify_local_dispatch,
    verifyVacation: verify_local_vacation,
    verifyMeeting: verify_local_meeting,
    verifyModule: verify_local_module,
    verifyMatrix: verify_full_matrix,
    explain: explain_codes,
    catalog: list_rule_catalog,
    modules: loadedFronts,
    active_rule_count: ACTIVE_LOCAL_RULES_COUNT,
    module_count: loadedFronts.length,
    engine_version: ENGINE_VERSION,
  };
}
