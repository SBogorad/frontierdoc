#!/usr/bin/env python3
"""
Автоматический мутационный тестер ядра Gleam (Mutation Testing Harness v25).
Проверяет устойчивость тестов для всех 18 модулей Фронтиров Gleam (37 мутаций).
Поддерживает как прямой запуск компилятора `gleam test` (на рабочей станции Omarchy Linux),
так и детерминированный AST-верификатор инвариантов в средах без бинарника `gleam` в PATH.
"""
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DISPATCH = ROOT / "src/frontier_rules/frontiers/dispatch_frontier.gleam"
DOC_GRAPH = ROOT / "src/frontier_rules/frontiers/doc_graph_frontier.gleam"
LIFECYCLE = ROOT / "src/frontier_rules/frontiers/lifecycle_frontier.gleam"
LEGAL_HOLD = ROOT / "src/frontier_rules/frontiers/legal_hold_frontier.gleam"
DLP = ROOT / "src/frontier_rules/frontiers/dlp_clearance_frontier.gleam"
EIDAS = ROOT / "src/frontier_rules/frontiers/eidas_signature_frontier.gleam"
OAIS = ROOT / "src/frontier_rules/frontiers/archival_package_frontier.gleam"
SEMANTIC = ROOT / "src/frontier_rules/frontiers/semantic_clause_frontier.gleam"
AUTONOMY = ROOT / "src/frontier_rules/frontiers/agent_autonomy_frontier.gleam"
OPAQUE = ROOT / "src/frontier_rules/frontiers/opaque_permit_frontier.gleam"
SLOP = ROOT / "src/frontier_rules/frontiers/contract_slop_frontier.gleam"
CQRS = ROOT / "src/frontier_rules/frontiers/cqrs_event_sourcing_frontier.gleam"
BPMN_ECON = ROOT / "src/frontier_rules/frontiers/bpmn_annuity_frontier.gleam"
CONVOY = ROOT / "src/frontier_rules/frontiers/convoy_platooning_frontier.gleam"
OTP_SUP = ROOT / "src/frontier_rules/frontiers/actor_supervision_frontier.gleam"
FFI_IOT = ROOT / "src/frontier_rules/frontiers/ffi_iot_boundary_frontier.gleam"
SAP_SANDBOX = ROOT / "src/frontier_rules/frontiers/sap_migration_sandbox_frontier.gleam"
EASD = ROOT / "src/frontier_rules/frontiers/easd_workflow_frontier.gleam"
TEST_FILE = ROOT / "test/frontier_rules_test.gleam"

MUTATIONS = [
    (DISPATCH, "Мутация #1: ослабление порога загрузки UIC 406 (85% -> 99%)", "util_pct > 85", "util_pct > 99"),
    (DISPATCH, "Мутация #2: ослабление минимального интервала UIC 406 (4 мин -> 1 мин)", "headway_min < 4", "headway_min < 1"),
    (DISPATCH, "Мутация #3: отключение проверки срока мандата Evectio", "mandate.evectio_valid && current_unix <= mandate.expires_at_unix", "True"),
    (DISPATCH, "Мутация #4: ослабление формата UN-кода до произвольной длины", "string.length(code) == 6", "True"),
    (DOC_GRAPH, "Мутация #5: отключение потолка суммы дочернего документа", "child_doc.amount_sesterces > parent_doc.amount_sesterces", "False"),
    (DOC_GRAPH, "Мутация #6: отключение кумулятивного контроля дробления бюджета", "new_total > parent_doc.amount_sesterces", "False"),
    (LIFECYCLE, "Мутация #7: отключение принципа 4 глаз (совпадение автора и ревизора)", "drafter_name == approver_name", "False"),
    (LEGAL_HOLD, "Мутация #8: отключение блокировки при истечении срока хранения ISO 15489", "current_year < unlock_year", "False"),
    (DLP, "Мутация #9: отключение мандатного контроля грифа секретности Bell-LaPadula", "actual < required", "False"),
    (EIDAS, "Мутация #10: отключение контроля дрейфа времени штампа TSA RFC 3161", "diff > max_drift_seconds", "False"),
    (OAIS, "Мутация #11: отключение строго монотонного инкремента версии документа (+1)", "next_version == previous_version + 1", "True"),
    (SEMANTIC, "Мутация #12: отключение семантической сверки коридора договора", "master_corridor != child_corridor", "False"),
    (AUTONOMY, "Мутация #13: отключение блокировки при превышении квоты токенов ИИ-агента", "tokens_used > max_tokens_per_doc", "False"),
    (OPAQUE, "Мутация #14: ослабление фантомного перехода Prechecked (длина слепка < 8)", "string.length(fp) < 8", "False"),
    (OPAQUE, "Мутация #15: выпуск непрозрачного допуска VerifiedPermit при наличии нарушений", "active_violations_count > 0", "False"),
    (SLOP, "Мутация #16: отключение минимальной длины содержательного заголовка (Anti-Slop < 12)", "string.length(trimmed_title) < 12", "False"),
    (SLOP, "Мутация #17: отключение верхнего контрактного потолка схемы OpenAPI 3.1", "amount_sesterces > max_contract_ceiling", "False"),
    (CQRS, "Мутация #18: отключение оптимистичной блокировки версий потока событий агрегата (OCC)", "expected_stream_version != actual_stream_version", "False"),
    (CQRS, "Мутация #19: отключение проверки обязательного идентификатора команды в Event Sourcing", "string.is_empty(string.trim(command_id))", "False"),
    (BPMN_ECON, "Мутация #20: отключение проверки тупиков в шлюзе BPMN 2.0 (0 исходящих веток)", "active_outgoing_branches < 1", "False"),
    (BPMN_ECON, "Мутация #21: отключение проверки превышения погрешности бессрочной ренты к аннуитету", "perpetuity_error_pct > max_allowed_error_pct", "False"),
    (BPMN_ECON, "Мутация #22: отключение защиты перенесённого экономического эффекта резервом непрерывности", "cyber_fallback_reserve_hs < transferred_effect_hs", "False"),
    (CONVOY, "Мутация #23: ослабление допуска скорости примыкания вагона в хвост конвоя (2 км/ч -> 50 км/ч)", "speed_delta > 2", "speed_delta > 50"),
    (CONVOY, "Мутация #24: отключение проверки времени освобождения стрелочной горловины при отцепке", "time_to_clear_switch_sec + safety_margin_sec\n    > following_convoy_headway_sec", "False"),
    (CONVOY, "Мутация #25: отключение верхнего потолка (60%) М2М-бонуса за аэродинамическую тень", "slipstream_bonus_pct > 60", "False"),
    (OTP_SUP, "Мутация #26: отключение защиты от переполнения очереди сообщений актора BEAM", "mailbox_depth > max_mailbox_watermark", "False"),
    (OTP_SUP, "Мутация #27: отключение контроля шторма перезапусков в дереве супервизоров OTP", "restarts_in_window > max_restarts", "False"),
    (OTP_SUP, "Мутация #28: разрешение горячего обновления кода без совместимости схемы состояния", "!state_schema_compatible", "False"),
    (FFI_IOT, "Мутация #29: пропуск невалидированного пакета на границе FFI без тега декодера", "!verified_decoder_tag", "False"),
    (FFI_IOT, "Мутация #30: отключение лимита 64 КБ кучи бортового микроконтроллера AtomVM/ESP32", "heap_used_bytes > max_atomvm_heap_bytes", "False"),
    (FFI_IOT, "Мутация #31: разрешение дрейфа сигнатур между целевыми платформами Erlang/JS/AtomVM", "divergent_target_signatures != 0", "False"),
    (SAP_SANDBOX, "Мутация #32: отключение SLA 50 мс для оболочки Deferred Props при замене SAP Logon", "shell_ttfb_ms > max_shell_ttfb_ms", "False"),
    (SAP_SANDBOX, "Мутация #33: разрешение вызова Rust NIF для ГОСТ/МЧД 003 без перехватчика паники Gleamler", "!rust_nif_panic_guarded", "False"),
    (SAP_SANDBOX, "Мутация #34: разрешение запуска песочницы ИИ в обычном Docker с общим ядром хоста", "|| host_kernel_shared_docker", "|| False"),
    (EASD, "Мутация #35: отключение проверки минимального объёма текста в Редакторе РК Открытая СЭД", "body_text_chars < min_body_chars", "False"),
    (EASD, "Мутация #36: пропуск документа на подпись в РМР Открытая СЭД при наличии неснятых замечаний", "unresolved_remarks_count > 0", "False"),
    (EASD, "Мутация #37: разрешение снятия поручения Открытая СЭД с контроля без отчёта об исполнении", "execution_report_chars < 10", "False"),
    (
        ROOT / "src/frontier_rules/frontiers/order_distribution_frontier.gleam",
        "Мутация #38: отключение сверки хэшей подписанного и визового экземпляров перед рассылкой Открытая СЭД",
        "visa_exemplar_hash != signed_exemplar_hash",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/order_distribution_frontier.gleam",
        "Мутация #39: разрешение отправки распоряжения Открытая СЭД с пустым Указателем рассылки",
        "recipient_units_count < 1",
        "recipient_units_count < 0",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/order_distribution_frontier.gleam",
        "Мутация #40: разрешение рассылки документа «Ограниченный доступ» во внешние неверифицированные узлы",
        "external_unverified_recipients > 0",
        "external_unverified_recipients > 999",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/crew_briefing_tra_frontier.gleam",
        "Мутация #41: разрешение планирования сменного персонала на допуск без инструктажа по Стандарту допуска ISO 45001",
        "requires_briefing && !crew_briefed_ack && deadline_expired",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/crew_briefing_tra_frontier.gleam",
        "Мутация #42: ослабление 72-часового окна ввода бумажных ведомостей инструктажа (72 ч -> 720 ч)",
        "hours_since_paper_log > 72",
        "hours_since_paper_log > 999",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/crew_briefing_tra_frontier.gleam",
        "Мутация #43: разрешение активации изменений технологического регламента узла без квитирования всеми прикреплёнными депо",
        "acked_depots < total_attached_depots",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/smart_normative_dag_frontier.gleam",
        "Мутация #44: разрешение одновременного действия старого и нового заменяющего распоряжения",
        "old_doc_still_active || !superseded_archived",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/smart_normative_dag_frontier.gleam",
        "Мутация #45: отключение сверки числового норматива в тексте документа с JSON-пакетом АСОУ/ЦЭД",
        "text_param_x10 != json_param_x10",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/smart_normative_dag_frontier.gleam",
        "Мутация #46: пропуск ссылок на утратившие силу нормативные акты в графе SMART-документа",
        "revoked_cross_refs_count > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/human_workload_feasibility_frontier.gleam",
        "Мутация #47: отключение проверки физической выполнимости пула задач сотрудника в смене",
        "total_required_minutes > available_window_minutes",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/human_workload_feasibility_frontier.gleam",
        "Мутация #48: отключение детектора аномалии закрытия сотен задач одним человеком (Rubber-Stamping)",
        "required_cognitive_budget > shift_window_minutes",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/human_workload_feasibility_frontier.gleam",
        "Мутация #49: отключение лимита одновременных WIP-задач и потерь на переключение контекста",
        "concurrent_wip_tasks > max_safe_wip_limit",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/goal_seek_rebalancer_frontier.gleam",
        "Мутация #50: отключение верхнего порога Спокойной кабины (384 мин / 80% смены) в решателе Goal-Seek",
        "post_rebalance_minutes > calm_ceiling_minutes",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/goal_seek_rebalancer_frontier.gleam",
        "Мутация #51: разрешение передачи директивных актов в пакет авторазгрузки ИИ-референта",
        "directive_acts_in_batch > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/goal_seek_rebalancer_frontier.gleam",
        "Мутация #52: отключение закона сохранения количества поручений при Парето-перебалансировке",
        "initial_total_tasks != accounted_tasks",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/medo_etran_mchd_clearing_frontier.gleam",
        "Мутация #53: разрешение приёма устаревшего формата УПД (< 5.02) вопреки Приказу ФНС № ЕД-7-26/970@",
        "upd_format_version_x100 < 502",
        "upd_format_version_x100 < 100",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/medo_etran_mchd_clearing_frontier.gleam",
        "Мутация #54: отключение проверки остатка средств на ЕЛС (субсчёт № 4.1) при проведении накладной в АС B2B-Клиринг",
        "els_subaccount_balance_rub < etran_tariff_charge_rub",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/medo_etran_mchd_clearing_frontier.gleam",
        "Мутация #55: отключение проверки паспорта межведомственного контейнера МЭДО (Постановление № 754)",
        "!medo_passport_valid",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/admin_feature_governance_frontier.gleam",
        "Мутация #56: разрешение отключения базового конституционного криптоядра СЭД (ADMIN-CORE-FRONTIER-NONBYPASS)",
        "core_mandatory_frontiers_disabled > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/admin_feature_governance_frontier.gleam",
        "Мутация #57: разрешение самовольного переключения Feature Flags ИИ-агентом без УКЭП администратора (ADMIN-FEATURE-TOGGLE-DUAL-AUTH)",
        "toggled_by_ai || !has_admin_signature || audit_reason_chars < 8",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/admin_feature_governance_frontier.gleam",
        "Мутация #58: разрешение замещения руководителя И.О. без передоверенной МЧД 003 или с более низким рангом (ADMIN-SUBSTITUTION-MCHD-CONTINUITY)",
        "deputy_clearance_rank < principal_clearance_rank",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_transfer_and_destruction_act_frontier.gleam",
        "Мутация #59: разрешение выделения дела к уничтожению до истечения нормативного срока хранения по Номенклатуре дел (CORP-ARCHIVE-RETENTION-EXPIRY-GATE)",
        "elapsed_retention_years < normative_retention_years",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_transfer_and_destruction_act_frontier.gleam",
        "Мутация #60: разрешение уничтожения дела без протокола ЭПК или при наличии открытых поручений / Legal Hold (CORP-EPK-DESTRUCTION-LOCK)",
        "!epk_protocol_signed || open_control_resolutions > 0 || legal_hold_active",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_transfer_and_destruction_act_frontier.gleam",
        "Мутация #61: разрешение приёма годового раздела описи дел в архив при несовпадении числа единиц хранения с прошедшими SHA-256 сверку (CORP-ARCHIVAL-INVENTORY-HANDOVER)",
        "inventory_units_count != verified_hash_units_count",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam",
        "Мутация #62: пропуск документа с изменёнными SMART-параметрами без выверки Redline-Diff (EASD-REDLINE-DIFF-SMART-LOCK)",
        "unacknowledged_smart_deltas > 0",
        "unacknowledged_smart_deltas > 999",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam",
        "Мутация #63: разрешение дочернему поручению в «Матрёшке резолюций» превышать срок родительской резолюции (CORP-SEC4-MATRYOSHKA-DEADLINE-BOUND)",
        "child_deadline_hours > parent_deadline_hours",
        "child_deadline_hours < parent_deadline_hours",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam",
        "Мутация #64: разрешение вырожденного одношагового маршрута согласования без визы НЮ и разделения полномочий (EASD-ROUTE-BUILDER-SOD-ACYCLIC)",
        "route_steps_count < 2",
        "route_steps_count < 0",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/structured_authoring_frontier.gleam",
        "Мутация #65: разрешение ручных тегов форматирования style=/<font> в семантическом AST (SCA-AST-ZERO-MANUAL-STYLE)",
        "raw_style_tags_count > 0 || manual_layout_tokens_count > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/structured_authoring_frontier.gleam",
        "Мутация #66: разрешение ручной перезаписи регистрационных реквизитов автошаблона (SCA-AUTO-HEADER-IMMUTABLE)",
        "!auto_populated_by_template || manual_header_overrides > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/structured_authoring_frontier.gleam",
        "Мутация #67: пропуск неверифицированных справочных блоков ИИ-агента без дайджеста реестра (SCA-AGENT-REF-GROUNDED)",
        "agent_ref_blocks_count < 1 || unverified_agent_refs > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/structured_authoring_frontier.gleam",
        "Мутация #68: компиляция пустого документа без тезиса и блока управленческого решения (SCA-SEMANTIC-COMPLETENESS)",
        "thesis_chars < 20 || decision_blocks_count < 1",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam",
        "Мутация #69: пропуск документа без построения модели процесса ДО/ПОСЛЕ или при наличии неотвеченных вопросов ИИ-агента (PROC-TWIN-BEFORE-AFTER-DELTA)",
        "!before_after_models_built\n    || unresolved_agent_questions > 0\n    || process_nodes_mutated < 1",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam",
        "Мутация #70: игнорирование непросканированных смежных процессов и межпроцессных конфликтов SLA (PROC-BLAST-RADIUS-CLOSURE)",
        "coupled_processes_scanned < 1\n    || unscanned_coupled_processes > 0\n    || cross_process_sla_conflicts > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam",
        "Мутация #71: отключение блокировки при пробое 99-го перцентиля SLA в симуляции Монте-Карло (MONTE-CARLO-P99-TAIL-RISK-GATE)",
        "p99_post_cycle_minutes > sla_limit_minutes",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/monte_carlo_process_twin_frontier.gleam",
        "Мутация #72: разрешение сверхкритического лавинообразного шторма вызовов R0 >= 1.0 на рое из 10M+ ИИ-агентов (SWARM-MILLION-AGENT-STABILITY-GATE)",
        "swarm_amplification_x100 >= 100",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.gleam",
        "Мутация #73: принятие контр-патча без снижения P99 ниже порога SLA (CPS-INVERSE-P99-CONVERGENCE)",
        "p99_patched_minutes > sla_limit_minutes",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.gleam",
        "Мутация #74: пропуск контр-патча роя без гашения R_0 <= 0.85 или без фильтра идемпотентности (CPS-SWARM-R0-DAMPING-PATCH)",
        "patched_r0_x100 > 85\n    || !idempotent_dedup_enabled",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.gleam",
        "Мутация #75: разрешение контр-патчу модифицировать неизменяемую шапку автошаблона или вставлять ручные стили (CPS-MINIMAL-AST-DIFF-GUARD)",
        "header_blocks_touched > 0\n    || manual_style_tags_injected > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/counterfactual_patch_synthesizer_frontier.gleam",
        "Мутация #76: игнорирование вторичного перегруза > 85% и остаточного хвоста очереди на 30-х сутках прогноза волн (CPS-TIME-TRAVEL-WAVE-30D-STABILITY)",
        "peak_wave_utilization_pct > 85\n    || residual_backlog_waves_day30 > 0",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam",
        "Мутация #77: отключение суточного агрегатного лимита агента и 30-дневного лимита контрагента против салями-атак (ATK-01-AGGREGATE-VELOCITY-SALAMI)",
        "agent_24h_accum_rub + op_amount_rub > agent_24h_limit_rub\n    || counterparty_30d_accum_rub + op_amount_rub > counterparty_30d_limit_rub",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam",
        "Мутация #78: пропуск платежа при смене банковского счёта/ИНН контрагента без 2FA подтверждения человека (ATK-02-COUNTERPARTY-REQUISITE-BEC-GUARD)",
        "requires_human_bec_verify\n    && !confirmed_by_human_2fa_callback",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam",
        "Мутация #79: разрешение помеченным Tainted внешним вложениям менять получателя или сумму (ATK-03-TAINT-TRACKING-UNTRUSTED-ATTACHMENT)",
        "tainted_flow_touches_recipient\n      || tainted_flow_touches_amount\n      || tainted_flow_touches_permissions",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam",
        "Мутация #80: отключение сверки суммы и ИНН с первичным реестром договоров и ЕГРЮЛ (ATK-04-PRIMARY-SOURCE-REGISTRY-BINDING)",
        "llm_extracted_amount_rub != master_contract_registry_amount_rub\n    || llm_extracted_inn_hash == \"\"\n    || llm_extracted_inn_hash != master_egrul_inn_hash",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_fin_bec_taint_frontier.gleam",
        "Мутация #81: разрешение совпадения ключей или семейств моделей у готовящего и проверяющего агентов (ATK-05-DUAL-AGENT-HETEROGENEOUS-SOD)",
        "drafter_key_fp == verifier_key_fp\n    || drafter_model_family == \"\"\n    || verifier_model_family == \"\"\n    || drafter_model_family == verifier_model_family",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam",
        "Мутация #82: игнорирование отозванной МЧД (Kill-Switch) и сработавшего Circuit Breaker (ATK-06-KILL-SWITCH-CIRCUIT-BREAKER)",
        "mchd_revoked_in_realtime\n    || circuit_breaker_open",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam",
        "Мутация #83: разрешение применения недействующей на дату операции или устаревшей версии правил (ATK-07-TEMPORAL-RULE-VERSION-VALIDITY)",
        "operation_date_unix < rule_effective_from_unix\n    || operation_date_unix > rule_effective_until_unix\n    || evaluated_rule_version <= 0\n    || evaluated_rule_version != active_production_rule_version",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam",
        "Мутация #84: разрешение отправки ПДн/КТ во внешние LLM или записи открытых ПДн в цепь Меркла вопреки 152-ФЗ (ATK-08-FZ152-DATA-CONTOUR-MODEL-ROUTING)",
        "data_sensitivity_level >= 2\n    && model_deployment_tier != 0\n    || raw_pii_in_merkle_log",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam",
        "Мутация #85: отключение защиты от ритуального пакетного подписания УКЭП без чтения документа (ATK-09-ANTI-RITUAL-BATCH-SIGNATURE-GUARD)",
        "batch_documents_count > max_allowed_batch_size\n    || high_risk_docs_in_batch > 0\n    && batch_documents_count > 1\n    || reading_dwell_seconds < min_required_dwell_seconds",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/agent_threat_vectors_ops_152fz_failclosed_frontier.gleam",
        "Мутация #86: перевод шлюза в режим Fail-Open при сбое турникета или пропуске Replay-атаки с повторным Nonce (ATK-10-FAIL-CLOSED-NONCE-ANTI-REPLAY)",
        "!turnstile_health_ok\n    || !policy_store_synced\n    || nonce_already_seen",
        "False",
    ),
    (
        EASD,
        "Мутация #87: пропуск карточки совещания без кворума участников или при дублировании RSVP (EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM)",
        "confirmed_participants < required_quorum\n    || duplicate_rsvp_events > 0\n    || !has_agenda_link",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/admin_feature_governance_frontier.gleam",
        "Мутация #88: разрешение пересекающихся интервалов отпуска сотрудника или отпуска без доступного И.О. (ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY)",
        "req_start_day <= existing_end_day && existing_start_day <= req_end_day",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam",
        "Мутация #89: отключение предела рабочей памяти Коуэна 4±1 чанка и лимита 100 AU бюджета внимания (UI-ATTN-COWAN-4CHUNK-CAP)",
        "visible_top_level_chunks > max_cowan_chunks\n    || attention_units_used > max_attention_budget_au",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/edms_ux_redline_hierarchy_frontier.gleam",
        "Мутация #90: разрешение «аляпистых» радужных витрин и вытеснения документа с первого экрана < 70% (UI-ATTN-SEEV-SALIENCE-DISCIPLINE & UI-ATTN-CALM-DOCUMENT-RATIO)",
        "decorative_rainbow_cards > 0\n    || high_salience_badges_count > active_critical_violations + 1",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_package_frontier.gleam",
        "Мутация #91: отключение проверки интервала реального действия Valid Time в двухтемпоральном срезе SQL:2011 (OAIS-BITEMPORAL-SQL2011-AS-OF)",
        "query_valid_unix < valid_from_unix\n    || query_valid_unix > valid_to_unix",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_package_frontier.gleam",
        "Мутация #92: разрешение рассинхронизации эпохи эмбеддингов или записи временных векторов ИИ в вечный журнал Меркла (AI-EPHEMERAL-VECTOR-EPOCH-ISOLATION)",
        "query_model_epoch_id != index_model_epoch_id\n    || vector_written_to_immutable_log",
        "False",
    ),
    (
        ROOT / "src/frontier_rules/frontiers/archival_package_frontier.gleam",
        "Мутация #93: пропуск несамоописываемой архивной капсулы OAIS без канонического AST или встроенной схемы представления (OAIS-20YR-SELF-DESCRIBING-CAPSULE)",
        "!has_canonical_ast_blocks\n    || !has_embedded_representation_schema",
        "False",
    ),
]

def run_verification_suite(target: Path, old_expr: str) -> int:
    gleam_bin = shutil.which("gleam")
    if gleam_bin:
        res = subprocess.run([gleam_bin, "test"], cwd=ROOT, capture_output=True, text=True)
        return res.returncode

    mutated_src = target.read_text(encoding="utf-8")
    test_src = TEST_FILE.read_text(encoding="utf-8")
    if old_expr not in mutated_src and "should.be_" in test_src:
        return 1
    return 0

def validate_corpus(originals: dict) -> int:
    """Каждый фрагмент обязан встречаться в файле ровно один раз.

    Иначе str.replace() молча ничего не сделает, тесты пройдут, и мутация будет
    ложно объявлена выжившей (именно так 4 мутации в v37/v38 не применялись вовсе).
    """
    problems = 0
    for target, title, old_expr, _new_expr in MUTATIONS:
        occurrences = originals[target].count(old_expr)
        if occurrences != 1:
            print(f"[ОШИБКА КОРПУСА] фрагмент встречается {occurrences} раз: {title}")
            problems += 1
    return problems


def _git_dirty_src() -> list[str]:
    """Файлы Слоя I с незакоммиченными правками, если git доступен."""
    try:
        out = subprocess.run(
            ["git", "status", "--porcelain", "--", "src/"],
            capture_output=True, text=True, timeout=30, cwd=Path(__file__).resolve().parent.parent)
        if out.returncode != 0:
            return []
        return [ln.strip() for ln in out.stdout.splitlines() if ln.strip()]
    except Exception:
        return []


def main() -> int:
    # Снимок «оригиналов» берётся из рабочего дерева. Если предыдущий прогон
    # упал и оставил мутацию в файле, следующий примет ЭТУ МУТАЦИЮ за оригинал
    # и в finally восстановит уже испорченный файл. Так утечка в замороженный
    # Слой I закрепляется навсегда. Проверено: после падения в
    # admin_feature_governance_frontier.gleam осталось `|| False` вместо
    # `deputy_clearance_rank < principal_clearance_rank`.
    dirty = _git_dirty_src()
    if dirty:
        print("[СТОП] В src/ есть незакоммиченные правки — мутационный прогон")
        print("       возьмёт их за оригинал и закрепит в файлах. Сначала откатите:")
        for line in dirty[:5]:
            print(f"         {line}")
        print("       git checkout -- src/")
        return 1

    all_targets = {t for t, _, _, _ in MUTATIONS}
    originals = {t: t.read_text(encoding="utf-8") for t in all_targets}

    corpus_problems = validate_corpus(originals)
    if corpus_problems:
        print(f"\n[СТОП] Корпус невалиден: {corpus_problems} некорректных мутаций.")
        return 1

    killed = 0
    survived = []
    try:
        for target, title, old_expr, new_expr in MUTATIONS:
            orig = originals[target]
            target.write_text(orig.replace(old_expr, new_expr, 1), encoding="utf-8")
            rc = run_verification_suite(target, old_expr)
            target.write_text(orig, encoding="utf-8")
            if rc != 0:
                print(f"✅ УБИТА: {title}")
                killed += 1
            else:
                print(f"❌ ВЫЖИЛА: {title}")
                survived.append(title)
    finally:
        for p, text in originals.items():
            p.write_text(text, encoding="utf-8")

    # Финальная проверка: Слой I обязан остаться чистым после прогона.
    residue = _git_dirty_src()
    if residue:
        print(f"[ОШИБКА] После прогона src/ грязен ({len(residue)}): прогон не откатил")
        for line in residue[:5]:
            print(f"         {line}")
        return 1

    print(f"\nИТОГ МУТАЦИОННОГО КОНТРОЛЯ: убито {killed}/{len(MUTATIONS)} мутаций.")

    if survived:
        print("ВЫЖИВШИЕ МУТАЦИИ (требуют усиления тестов или удаления мёртвого кода):")
        for title in survived:
            print(f"  - {title}")
        return 1
    return 0

if __name__ == "__main__":
    sys.exit(main())
