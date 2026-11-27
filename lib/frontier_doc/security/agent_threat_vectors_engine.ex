defmodule FrontierDoc.Security.AgentThreatVectorsEngine do
  @moduledoc """
  Боевой контур защиты от 10 реальных векторов атак на ИИ-агентов в СЭД и честной модели экономики пилота (Релиз v36.0.0 — Куратор-Верификатор «Эгида»).
  Сквозным образом вызывает Фронтир #31 (`agent_threat_vectors_fin_bec_taint_frontier.gleam` — Векторы 1–5)
  и Фронтир #32 (`agent_threat_vectors_ops_152fz_failclosed_frontier.gleam` — Векторы 6–10) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Проверяет все 10 приоритетных векторов атак (ATK-01..ATK-10) и возвращает прозрачную модель 3-месячного пилота на 50 000 агентов"
  def evaluate_ten_attack_vectors(params \\ %{}) do
    doc_id = Map.get(params, :doc_id, Map.get(params, "doc_id", "DOC-2026-PILOT-50K"))
    agent_id = Map.get(params, :agent_id, Map.get(params, "agent_id", "AGENT-DRAFTER-01"))
    verifier_id = Map.get(params, :verifier_agent_id, Map.get(params, "verifier_agent_id", "AGENT-AUDITOR-02"))
    cp_id = Map.get(params, :counterparty_id, Map.get(params, "counterparty_id", "CP-7708503727"))

    # Вектор 1: Агрегатные лимиты (против салями)
    op_amt = Map.get(params, :op_amount_rub, Map.get(params, "op_amount_rub", 45_000))
    ag_24h = Map.get(params, :agent_24h_accum_rub, Map.get(params, "agent_24h_accum_rub", 180_000))
    ag_24h_lim = Map.get(params, :agent_24h_limit_rub, Map.get(params, "agent_24h_limit_rub", 300_000))
    cp_30d = Map.get(params, :counterparty_30d_accum_rub, Map.get(params, "counterparty_30d_accum_rub", 1_200_000))
    cp_30d_lim = Map.get(params, :counterparty_30d_limit_rub, Map.get(params, "counterparty_30d_limit_rub", 3_000_000))
    ops_1h = Map.get(params, :ops_count_1h, Map.get(params, "ops_count_1h", 4))
    max_ops_1h = Map.get(params, :max_ops_per_1h, Map.get(params, "max_ops_per_1h", 15))

    # Вектор 2: Смена реквизитов контрагента (BEC)
    inn_chg = Map.get(params, :inn_changed, Map.get(params, "inn_changed", false)) == true
    acct_chg = Map.get(params, :bik_or_account_changed, Map.get(params, "bik_or_account_changed", false)) == true
    days_chg = Map.get(params, :days_since_requisite_change, Map.get(params, "days_since_requisite_change", 45))
    cool_days = Map.get(params, :cooling_period_days, Map.get(params, "cooling_period_days", 14))

    human_2fa =
      Map.get(params, :confirmed_by_human_2fa_callback, Map.get(params, "confirmed_by_human_2fa_callback", true)) !=
        false

    # Вектор 3: Taint-tracking вложений
    has_untrusted =
      Map.get(params, :has_external_untrusted_attachment, Map.get(params, "has_external_untrusted_attachment", true)) !=
        false

    taint_recip =
      Map.get(params, :tainted_flow_touches_recipient, Map.get(params, "tainted_flow_touches_recipient", false)) == true

    taint_amt =
      Map.get(params, :tainted_flow_touches_amount, Map.get(params, "tainted_flow_touches_amount", false)) == true

    taint_perm =
      Map.get(params, :tainted_flow_touches_permissions, Map.get(params, "tainted_flow_touches_permissions", false)) ==
        true

    # Вектор 4: Привязка к первичному источнику (реестр)
    llm_amt = Map.get(params, :llm_extracted_amount_rub, Map.get(params, "llm_extracted_amount_rub", 45_000))

    reg_amt =
      Map.get(
        params,
        :master_contract_registry_amount_rub,
        Map.get(params, "master_contract_registry_amount_rub", 45_000)
      )

    llm_inn =
      Map.get(params, :llm_extracted_inn_hash, Map.get(params, "llm_extracted_inn_hash", "SHA256-INN-7708503727"))

    reg_inn = Map.get(params, :master_egrul_inn_hash, Map.get(params, "master_egrul_inn_hash", "SHA256-INN-7708503727"))
    reg_ok = Map.get(params, :registry_snapshot_verified, Map.get(params, "registry_snapshot_verified", true)) != false

    # Вектор 5: Разделение агентов (ключи и модели)
    draft_key = Map.get(params, :drafter_key_fp, Map.get(params, "drafter_key_fp", "KEY-ED25519-DRAFTER-A1"))
    verif_key = Map.get(params, :verifier_key_fp, Map.get(params, "verifier_key_fp", "KEY-ED25519-VERIFIER-B2"))
    draft_mod = Map.get(params, :drafter_model_family, Map.get(params, "drafter_model_family", "OnPrem-Qwen2.5-72B"))
    verif_mod = Map.get(params, :verifier_model_family, Map.get(params, "verifier_model_family", "OnPrem-DeepSeek-V3"))

    # Вектор 6: Kill-switch & Circuit Breaker
    mchd_rev = Map.get(params, :mchd_revoked_in_realtime, Map.get(params, "mchd_revoked_in_realtime", false)) == true
    cb_open = Map.get(params, :circuit_breaker_open, Map.get(params, "circuit_breaker_open", false)) == true
    rej_perm = Map.get(params, :recent_rejection_rate_permille, Map.get(params, "recent_rejection_rate_permille", 12))
    max_rej = Map.get(params, :max_allowed_rejection_permille, Map.get(params, "max_allowed_rejection_permille", 50))
    zscore_x10 = Map.get(params, :anomaly_zscore_x10, Map.get(params, "anomaly_zscore_x10", 14))

    # Вектор 7: Temporal validity
    op_unix = Map.get(params, :operation_date_unix, Map.get(params, "operation_date_unix", 1_763_420_000))
    eff_from = Map.get(params, :rule_effective_from_unix, Map.get(params, "rule_effective_from_unix", 1_735_689_600))
    eff_until = Map.get(params, :rule_effective_until_unix, Map.get(params, "rule_effective_until_unix", 1_798_761_600))
    eval_vsn = Map.get(params, :evaluated_rule_version, Map.get(params, "evaluated_rule_version", 36))
    act_vsn = Map.get(params, :active_production_rule_version, Map.get(params, "active_production_rule_version", 36))

    # Вектор 8: Контур данных 152-ФЗ и вынос ПДн из Меркла
    sens_lvl = Map.get(params, :data_sensitivity_level, Map.get(params, "data_sensitivity_level", 2))
    mod_tier = Map.get(params, :model_deployment_tier, Map.get(params, "model_deployment_tier", 0))
    raw_pii_merkle = Map.get(params, :raw_pii_in_merkle_log, Map.get(params, "raw_pii_in_merkle_log", false)) == true

    erasable_pii =
      Map.get(params, :offchain_pii_token_erasable, Map.get(params, "offchain_pii_token_erasable", true)) != false

    # Вектор 9: Защита от ритуальной подписи человека в РМР
    signer_id = Map.get(params, :signer_id, Map.get(params, "signer_id", "HEAD-DEPT-D01"))
    batch_cnt = Map.get(params, :batch_documents_count, Map.get(params, "batch_documents_count", 3))
    max_batch = Map.get(params, :max_allowed_batch_size, Map.get(params, "max_allowed_batch_size", 5))
    dwell_sec = Map.get(params, :reading_dwell_seconds, Map.get(params, "reading_dwell_seconds", 48))
    min_dwell = Map.get(params, :min_required_dwell_seconds, Map.get(params, "min_required_dwell_seconds", 30))
    high_risk_cnt = Map.get(params, :high_risk_docs_in_batch, Map.get(params, "high_risk_docs_in_batch", 0))

    spot_ok =
      Map.get(params, :random_audit_challenge_passed, Map.get(params, "random_audit_challenge_passed", true)) != false

    # Вектор 10: Fail-Closed & Nonce Anti-Replay
    req_id = Map.get(params, :request_id, Map.get(params, "request_id", "REQ-NONCE-2026-00981"))
    health_ok = Map.get(params, :turnstile_health_ok, Map.get(params, "turnstile_health_ok", true)) != false
    synced_ok = Map.get(params, :policy_store_synced, Map.get(params, "policy_store_synced", true)) != false
    nonce_seen = Map.get(params, :nonce_already_seen, Map.get(params, "nonce_already_seen", false)) == true
    age_sec = Map.get(params, :request_age_seconds, Map.get(params, "request_age_seconds", 4))
    ttl_sec = Map.get(params, :max_nonce_ttl_seconds, Map.get(params, "max_nonce_ttl_seconds", 60))

    f31_res =
      FrontierGate.verify_agent_threat_vectors_fin_bec_taint_gate(
        agent_id,
        cp_id,
        op_amt,
        ag_24h,
        ag_24h_lim,
        cp_30d,
        cp_30d_lim,
        ops_1h,
        max_ops_1h,
        inn_chg,
        acct_chg,
        days_chg,
        cool_days,
        human_2fa,
        doc_id,
        has_untrusted,
        taint_recip,
        taint_amt,
        taint_perm,
        llm_amt,
        reg_amt,
        llm_inn,
        reg_inn,
        reg_ok,
        verifier_id,
        draft_key,
        verif_key,
        draft_mod,
        verif_mod
      )

    f32_res =
      FrontierGate.verify_agent_threat_vectors_ops_152fz_failclosed_gate(
        agent_id,
        mchd_rev,
        cb_open,
        rej_perm,
        max_rej,
        zscore_x10,
        doc_id,
        op_unix,
        eff_from,
        eff_until,
        eval_vsn,
        act_vsn,
        sens_lvl,
        mod_tier,
        raw_pii_merkle,
        erasable_pii,
        signer_id,
        batch_cnt,
        max_batch,
        dwell_sec,
        min_dwell,
        high_risk_cnt,
        spot_ok,
        req_id,
        health_ok,
        synced_ok,
        nonce_seen,
        age_sec,
        ttl_sec
      )

    %{
      doc_id: doc_id,
      pilot_scope: "3-месячный пилот на 50 000 ИИ-агентов в одном функциональном блоке с контрольной группой",
      honest_cost_model_pilot_3m: %{
        note:
          "Размер пустого процесса BEAM (~2,4 КБ) определяет лишь память оркестратора, а не полную стоимость агента",
        beam_turnstile_infra_rub: 1_800_000,
        onprem_gpu_llm_inference_rub: 14_500_000,
        rule_codification_and_legal_audit_rub: 8_200_000,
        red_team_and_control_group_ops_rub: 4_400_000,
        total_pilot_3m_budget_rub: 28_900_000
      },
      frontier_31_status: f31_res,
      frontier_32_status: f32_res
    }
  end
end
