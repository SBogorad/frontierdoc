defmodule FrontierDoc.Pipeline.FrontierGate do
  @moduledoc """
  Шлюз вызова строго типизированного ядра Gleam из Elixir (Zero-cost BEAM FFI).
  В релизе v25 связывает ВСЕ 18 модулей Фронтиров Gleam (51 нормативный шифр) с боевым рантаймом Elixir:
  1) `dispatch_frontier`               : RBAC, мандаты Evectio, UIC 406, COTIF CIM/RID, IRS 30301, TOCTOU, Anti-Injection;
  2) `doc_graph_frontier`              : Ссылочная целостность DAG (`CUI -> CIM -> IRS`) и защита от Salami Slicing;
  3) `lifecycle_frontier`              : Автомат состояний FSM и принцип 4 глаз (`NIST-SOD-4EYES`);
  4) `legal_hold_frontier`             : Неотказуемость судебного удержания (`MOREQ-LEGAL-HOLD-FREEZE`) и сроки хранения;
  5) `dlp_clearance_frontier`          : Мандатный допуск Белла — ЛаПадулы (`NIST-MAC-CLEARANCE`) и DLP-фильтр секретов;
  6) `eidas_signature_frontier`        : Контроль квалифицированной ЭП QES (`EIDAS-QES-NONREPUDIATION`) и штампа времени TSA;
  7) `archival_package_frontier`       : Целостность архивных контейнеров OAIS (`OAIS-AIP-FIXITY`) и монотонность версий;
  8) `semantic_clause_frontier`        : Сверка коридора/пени с рамочным договором и идемпотентная дедупликация;
  9) `agent_autonomy_frontier`         : Квоты токенов/вызовов ИИ-сотрудника и защита от осцилляций самоисправления;
  10) `opaque_permit_frontier`         : Выпуск непрозрачного токена `VerifiedPermit` (Gleam Opaque Type);
  11) `contract_slop_frontier`         : Блокировка нейрослопа (`AI-ANTISLOP-SIGNAL`) и контрактных границ `OpenAPI 3.1`;
  12) `cqrs_event_sourcing_frontier`   : Контроль версий потоков событий OCC и каузальной тройки метаданных;
  13) `bpmn_annuity_frontier`          : Детерминизм шлюзов BPMN 2.0, формула аннуитета (слайд 8) и защита перенесённого эффекта;
  14) `convoy_platooning_frontier`     : Кинематика виртуальной сцепки вагонов (Tail-Join, Peel-Off) и М2М-клиринг аэротени;
  15) `actor_supervision_frontier`     : Обратное давление очередей BEAM, бюджет перезапусков OTP и Hot Code Swap `code_change/3`;
  16) `ffi_iot_boundary_frontier`      : Защита FFI-границы (`@external`), кадры AtomVM/ESP32 (64 КБ) и паритет таргетов;
  17) `sap_migration_sandbox_frontier` : Вытеснение SAP Logon (`Deferred Props <= 50 мс`), ГОСТ/МЧД 003 через Gleamler NIF и 3-уровневая песочница ИИ (Wasm/srt/Firecracker);
  18) `easd_workflow_frontier`         : Регламенты Открытая СЭД Корпорация «Синтез» (Типовой регламент СЭД, Регламент оперативного согласования SLA): обязательные реквизиты РК и редактора, кворум Листа согласования перед подписью в РМР и контроль закрытия резолюций/поручений.
  """

  @gleam_frontier :frontier_rules@frontiers@dispatch_frontier
  @gleam_graph :frontier_rules@frontiers@doc_graph_frontier
  @gleam_lifecycle :frontier_rules@frontiers@lifecycle_frontier
  @gleam_legal_hold :frontier_rules@frontiers@legal_hold_frontier
  @gleam_dlp :frontier_rules@frontiers@dlp_clearance_frontier
  @gleam_eidas :frontier_rules@frontiers@eidas_signature_frontier
  @gleam_oais :frontier_rules@frontiers@archival_package_frontier
  @gleam_semantic :frontier_rules@frontiers@semantic_clause_frontier
  @gleam_autonomy :frontier_rules@frontiers@agent_autonomy_frontier
  @gleam_opaque :frontier_rules@frontiers@opaque_permit_frontier
  @gleam_slop :frontier_rules@frontiers@contract_slop_frontier
  @gleam_bpmn :frontier_rules@frontiers@bpmn_annuity_frontier
  @gleam_convoy :frontier_rules@frontiers@convoy_platooning_frontier
  @gleam_otp :frontier_rules@frontiers@actor_supervision_frontier
  @gleam_ffi_iot :frontier_rules@frontiers@ffi_iot_boundary_frontier
  @gleam_sap_sandbox :frontier_rules@frontiers@sap_migration_sandbox_frontier
  @gleam_easd :frontier_rules@frontiers@easd_workflow_frontier
  @gleam_order_dist :frontier_rules@frontiers@order_distribution_frontier
  @gleam_crew_tra :frontier_rules@frontiers@crew_briefing_tra_frontier
  @gleam_smart_dag :frontier_rules@frontiers@smart_normative_dag_frontier
  @gleam_workload :frontier_rules@frontiers@human_workload_feasibility_frontier
  @gleam_goalseek :frontier_rules@frontiers@goal_seek_rebalancer_frontier
  @gleam_medo_etran :frontier_rules@frontiers@medo_etran_mchd_clearing_frontier
  @gleam_admin_gov :frontier_rules@frontiers@admin_feature_governance_frontier
  @gleam_archival_epk :frontier_rules@frontiers@archival_transfer_and_destruction_act_frontier
  @gleam_ux_redline :frontier_rules@frontiers@edms_ux_redline_hierarchy_frontier
  @gleam_sca :frontier_rules@frontiers@structured_authoring_frontier
  @gleam_mc_twin :frontier_rules@frontiers@monte_carlo_process_twin_frontier
  @gleam_cps :frontier_rules@frontiers@counterfactual_patch_synthesizer_frontier
  @gleam_atk_fin :frontier_rules@frontiers@agent_threat_vectors_fin_bec_taint_frontier
  @gleam_atk_ops :frontier_rules@frontiers@agent_threat_vectors_ops_152fz_failclosed_frontier

  @max_contract_ceiling 999_999_999

  @doc "Предпроверка черновика цифровым сотрудником без боевой рассылки"
  def precheck_draft(mandate_map, doc_map) do
    run_frontier(mandate_map, doc_map, :dry_run_precheck, [])
  end

  @doc "Канонический отпечаток документа — тот же, что попадает в FrontierReceipt.canonical_fingerprint"
  def compute_fingerprint(doc_map) do
    doc_map
    |> build_gleam_doc()
    |> @gleam_frontier.compute_canonical_fingerprint()
  end

  @doc "Боевая проверка документа, мандата, анти-слопа, QES/TSA и топологии маршрута через ядро Gleam"
  def verify_and_sign(mandate_map, doc_map, expected_fingerprint \\ nil, target_units \\ []) do
    with :ok <- verify_toctou_fingerprint(doc_map, expected_fingerprint) do
      run_frontier(mandate_map, doc_map, :live_dispatch, target_units)
    end
  end

  defp verify_toctou_fingerprint(_doc_map, nil), do: :ok
  defp verify_toctou_fingerprint(_doc_map, ""), do: :ok

  defp verify_toctou_fingerprint(doc_map, expected_fp) do
    gleam_doc = build_gleam_doc(doc_map)

    case @gleam_frontier.verify_toctou_fingerprint(gleam_doc, to_string(expected_fp)) do
      {:ok, nil} -> :ok
      {:error, v} -> {:quarantine, [format_violation(v)]}
    end
  end

  defp run_frontier(mandate_map, doc_map, mode, target_units) do
    gleam_actor = encode_actor_kind(Map.get(mandate_map, :actor_kind, :human))
    now_unix = sanitize_int(Map.get(mandate_map, :current_unix), System.system_time(:second))
    expires_at = sanitize_int(Map.get(mandate_map, :expires_at_unix), now_unix + 86_400)

    gleam_mandate =
      {:diploma_mandate, to_string(mandate_map.mandate_id), to_string(mandate_map.signer_name), mandate_map.role,
       mandate_map.home_unit, gleam_actor, mandate_map.evectio_valid == true, expires_at}

    gleam_doc = build_gleam_doc(doc_map)

    topology_violations =
      case mode do
        :live_dispatch when is_list(target_units) and target_units != [] ->
          case @gleam_frontier.verify_route_topology(Enum.map(target_units, &to_string/1)) do
            {:ok, nil} -> []
            {:error, v} -> [format_violation(v)]
          end

        _ ->
          []
      end

    slop_and_contract_violations = check_slop_and_contract_bounds(doc_map)

    eidas_violations =
      case mode do
        :live_dispatch -> check_eidas_and_tsa(doc_map, now_unix)
        _ -> []
      end

    extra_violations = topology_violations ++ slop_and_contract_violations ++ eidas_violations

    case {@gleam_frontier.verify_before_dispatch(gleam_mandate, gleam_doc, mode, now_unix), extra_violations} do
      {{:ok,
        {:frontier_receipt, frontier_name, doc_id, signer_name, actor_kind, origin_unit, policy_vsn, canonical_fp}},
       []} ->
        signature_hash =
          sign_canonical_sha256(
            frontier_name,
            gleam_mandate,
            gleam_doc,
            actor_kind,
            origin_unit,
            policy_vsn,
            canonical_fp
          )

        {ed25519_sig_hex, ed25519_pub_hex, ed25519_verified} =
          sign_and_verify_ed25519(signature_hash, to_string(mandate_map.mandate_id))

        case mint_gleam_opaque_permit(doc_id, canonical_fp, ed25519_pub_hex) do
          {:ok, opaque_permit_id} when ed25519_verified == true ->
            {:ok,
             %{
               frontier_name: frontier_name,
               doc_id: doc_id,
               signer_name: signer_name,
               actor_kind: actor_kind,
               origin_unit: origin_unit,
               policy_version: policy_vsn,
               canonical_fingerprint: canonical_fp,
               signature_sha256: signature_hash,
               ed25519_signature: ed25519_sig_hex,
               ed25519_public_key: ed25519_pub_hex,
               ed25519_verified: ed25519_verified,
               opaque_permit_id: opaque_permit_id
             }}

          _ ->
            {:quarantine,
             [
               %{
                 regulation_code: "F10-PERMIT-FAIL-CLOSED",
                 clause: "P0-SIGN-01",
                 description:
                   "Fail-closed: невозможно выпустить криптографический permit или подтвердить подпись Ed25519"
               }
             ]}
        end

      {{:ok, _}, extra_errs} ->
        {:quarantine, extra_errs}

      {{:error, violations}, extra_errs} ->
        {:quarantine, Enum.map(violations, &format_violation/1) ++ extra_errs}
    end
  end

  defp check_slop_and_contract_bounds(doc_map) do
    title = to_string(Map.get(doc_map, :title, ""))
    payload_summary = inspect(Map.get(doc_map, :payload, %{}))
    doc_id = to_string(Map.get(doc_map, :doc_id, ""))
    amount = sanitize_int(Map.get(doc_map, :amount_sesterces), 0)

    v1 =
      case @gleam_slop.verify_no_ai_slop_or_boilerplate(title, payload_summary) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_slop.verify_strict_contract_bounds(doc_id, amount, @max_contract_ceiling) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v1 ++ v2
  end

  defp check_eidas_and_tsa(doc_map, now_unix) do
    amount = sanitize_int(Map.get(doc_map, :amount_sesterces), 0)

    assurance =
      case Map.get(doc_map, :signature_assurance, :qualified) do
        :simple -> :simple_electronic_signature
        :advanced -> :advanced_electronic_signature
        _ -> :qualified_electronic_signature
      end

    revoked_ocsp = Map.get(doc_map, :cert_revoked_in_ocsp, false) == true
    tsa_unix = sanitize_int(Map.get(doc_map, :tsa_token_unix), now_unix)

    v1 =
      case @gleam_eidas.verify_qes_assurance_and_revocation(amount, assurance, revoked_ocsp) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_eidas.verify_tsa_timestamp_drift(now_unix, tsa_unix, 300) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v1 ++ v2
  end

  @doc "Проверка SMART-распоряжения, каскадной отмены старого акта и выверки параметров текста и JSON (Фронтир #21)"
  def verify_smart_normative_dag_gate(
        new_doc_id,
        replaces_existing,
        old_active,
        superseded_archived,
        metric_code,
        text_param_x10,
        json_param_x10,
        total_refs \\ 4,
        revoked_refs \\ 0
      ) do
    v1 =
      case @gleam_smart_dag.verify_smart_supersede_cascade(
             to_string(new_doc_id),
             replaces_existing == true,
             old_active == true,
             superseded_archived == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_smart_dag.verify_smart_param_extract_match(
             to_string(new_doc_id),
             to_string(metric_code),
             sanitize_int(text_param_x10, 805),
             sanitize_int(json_param_x10, 805)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_smart_dag.verify_smart_cross_ref_integrity(
             to_string(new_doc_id),
             sanitize_int(total_refs, 4),
             sanitize_int(revoked_refs, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка обратного решателя Goal-Seek для автобалансировки нагрузки в коридор Спокойной кабины (Фронтир #23)"
  def verify_goal_seek_rebalancer_gate(
        employee_id,
        initial_req_min,
        ai_offload_min,
        peer_shift_min,
        calm_ceiling_min,
        batch_id,
        delegated_microtasks,
        directive_acts,
        max_task_rub,
        mchd_limit_rub,
        department_id,
        initial_tasks,
        retained_tasks,
        shifted_tasks,
        ai_tasks
      ) do
    v1 =
      case @gleam_goalseek.verify_goal_seek_calm_corridor(
             to_string(employee_id),
             sanitize_int(initial_req_min, 960),
             sanitize_int(ai_offload_min, 480),
             sanitize_int(peer_shift_min, 160),
             sanitize_int(calm_ceiling_min, 384)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_goalseek.verify_ai_batch_delegation_safety(
             to_string(batch_id),
             sanitize_int(delegated_microtasks, 118),
             sanitize_int(directive_acts, 0),
             sanitize_int(max_task_rub, 120_000),
             sanitize_int(mchd_limit_rub, 150_000)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_goalseek.verify_pareto_task_conservation(
             to_string(department_id),
             sanitize_int(initial_tasks, 140),
             sanitize_int(retained_tasks, 12),
             sanitize_int(shifted_tasks, 10),
             sanitize_int(ai_tasks, 118)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка математической выполнимости задач в работе (WIP), перегрузки и аномалии фиктивного закрытия (Фронтир #22)"
  def verify_human_workload_feasibility_gate(
        employee_id,
        active_tasks,
        total_req_min,
        avail_window_min,
        closed_in_shift,
        min_cog_min,
        shift_window_min,
        concurrent_wip,
        max_safe_wip \\ 10,
        ctx_loss_pct \\ 18
      ) do
    v1 =
      case @gleam_workload.verify_concurrent_workload_feasibility(
             to_string(employee_id),
             sanitize_int(active_tasks, 6),
             sanitize_int(total_req_min, 310),
             sanitize_int(avail_window_min, 480)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_workload.verify_anti_rubber_stamping_rate(
             to_string(employee_id),
             sanitize_int(closed_in_shift, 14),
             sanitize_int(min_cog_min, 15),
             sanitize_int(shift_window_min, 480)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_workload.verify_cognitive_wip_saturation(
             to_string(employee_id),
             sanitize_int(concurrent_wip, 6),
             sanitize_int(max_safe_wip, 10),
             sanitize_int(ctx_loss_pct, 18)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка реквизитов РК Открытая СЭД, кворума Листа согласования перед подписью в РМР и закрытия поручений (Фронтир #18)"
  def verify_easd_workflow_gate(
        rk_number,
        body_chars,
        min_chars,
        addressees_count,
        editor_revision,
        collected_visas,
        required_visas,
        unresolved_remarks,
        instruction_id,
        has_executor \\ true,
        deadline_hours \\ 24,
        report_chars \\ 85
      ) do
    v1 =
      case @gleam_easd.verify_easd_registration_card(
             to_string(rk_number),
             sanitize_int(body_chars, 420),
             sanitize_int(min_chars, 40),
             sanitize_int(addressees_count, 3),
             sanitize_int(editor_revision, 1)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_easd.verify_easd_approval_sheet_before_sign(
             to_string(rk_number),
             sanitize_int(collected_visas, 4),
             sanitize_int(required_visas, 4),
             sanitize_int(unresolved_remarks, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_easd.verify_easd_resolution_control_closure(
             to_string(instruction_id),
             has_executor == true,
             sanitize_int(deadline_hours, 24),
             sanitize_int(report_chars, 85)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка кворума участников совещания при РК и идемпотентности подтверждения участия M1-M4 (Фронтир #18)"
  def verify_easd_meeting_quorum_gate(
        meeting_id,
        confirmed_participants \\ 5,
        required_quorum \\ 4,
        duplicate_rsvp_events \\ 0,
        has_agenda_link \\ true
      ) do
    case @gleam_easd.verify_meeting_quorum_and_idempotent_rsvp(
           to_string(meeting_id),
           sanitize_int(confirmed_participants, 5),
           sanitize_int(required_quorum, 4),
           sanitize_int(duplicate_rsvp_events, 0),
           has_agenda_link == true
         ) do
      :none -> :ok
      {:some, v} -> {:quarantine, [format_violation(v)]}
    end
  end

  @doc "Проверка операционных квот ИИ-референта и защита от осцилляций самоисправления (Фронтир #9)"
  def verify_agent_autonomy_step(attempt, max_attempts, prev_fp, current_fp, ops_used \\ 1, tokens_used \\ 1200) do
    v1 =
      case @gleam_autonomy.verify_agent_operational_quota(ops_used, 500, tokens_used, 32_000) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_autonomy.verify_no_self_repair_oscillation(
             sanitize_int(attempt, 1),
             sanitize_int(max_attempts, 3),
             to_string(prev_fp),
             to_string(current_fp)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка архивной целостности пакета OAIS SIP/AIP и монотонности версии (Фронтир #7)"
  def verify_archival_fixity_and_version(sip_sha256, aip_sha256, prev_vsn \\ 1, next_vsn \\ 2) do
    v1 =
      case @gleam_oais.verify_oais_aip_fixity(to_string(sip_sha256), to_string(aip_sha256)) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_oais.verify_monotonic_version_increment(
             sanitize_int(prev_vsn, 1),
             sanitize_int(next_vsn, 2)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка идемпотентной дедупликации и семантической совместимости коридора (Фронтир #8)"
  def verify_idempotency_and_semantics(candidate_fp, existing_fps, master_corridor \\ nil, child_corridor \\ nil) do
    v1 =
      case @gleam_semantic.verify_idempotent_deduplication(
             to_string(candidate_fp),
             Enum.map(existing_fps, &to_string/1)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      if is_binary(master_corridor) and is_binary(child_corridor) and master_corridor != "" and child_corridor != "" do
        case @gleam_semantic.verify_contract_clause_consistency(master_corridor, child_corridor, 500, 100) do
          :none -> []
          {:some, v} -> [format_violation(v)]
        end
      else
        []
      end

    case v1 ++ v2 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка вытеснения SAP Logon (Deferred Props <= 50 мс), ГОСТ/МЧД 003 через Gleamler NIF и 3-уровневой песочницы ИИ (Фронтир #17)"
  def verify_sap_migration_and_sandbox(
        tx_code,
        shell_ttfb_ms,
        max_ttfb_ms,
        typespec_wrapped,
        doc_id,
        streebog_bits,
        mchd_version,
        cprr_active,
        panic_guarded,
        sandbox_tier,
        cold_start_ms,
        max_cold_start_ms,
        shared_docker \\ false,
        egress_denied \\ true
      ) do
    v1 =
      case @gleam_sap_sandbox.verify_deferred_props_ttfb_sla(
             to_string(tx_code),
             sanitize_int(shell_ttfb_ms, 18),
             sanitize_int(max_ttfb_ms, 50),
             typespec_wrapped == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_sap_sandbox.verify_gost_mchd_gleamler_nif(
             to_string(doc_id),
             sanitize_int(streebog_bits, 256),
             sanitize_int(mchd_version, 3),
             cprr_active == true,
             panic_guarded == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_sap_sandbox.verify_ai_sandbox_tier_isolation(
             sanitize_int(sandbox_tier, 3),
             sanitize_int(cold_start_ms, 115),
             sanitize_int(max_cold_start_ms, 150),
             shared_docker == true,
             egress_denied == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка границы FFI, бортового телеметрического кадра AtomVM/ESP32 и паритета целевых платформ (Фронтир #16)"
  def verify_ffi_and_atomvm_boundary(
        boundary_id,
        schema_version,
        payload_bytes,
        max_frame_bytes,
        verified_decoder_tag,
        wagon_mcu_id,
        frame_magic_byte,
        heap_used_bytes,
        max_atomvm_heap_bytes,
        crc_valid,
        module_name,
        erlang_exports,
        js_exports,
        atomvm_exports,
        divergent_sigs \\ 0
      ) do
    v1 =
      case @gleam_ffi_iot.verify_ffi_boundary_envelope(
             to_string(boundary_id),
             sanitize_int(schema_version, 25),
             sanitize_int(payload_bytes, 512),
             sanitize_int(max_frame_bytes, 4096),
             verified_decoder_tag == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_ffi_iot.verify_atomvm_embedded_telemetry_frame(
             to_string(wagon_mcu_id),
             sanitize_int(frame_magic_byte, 253),
             sanitize_int(heap_used_bytes, 28_672),
             sanitize_int(max_atomvm_heap_bytes, 65_536),
             crc_valid == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_ffi_iot.verify_multi_target_signature_parity(
             to_string(module_name),
             sanitize_int(erlang_exports, 3),
             sanitize_int(js_exports, 3),
             sanitize_int(atomvm_exports, 3),
             sanitize_int(divergent_sigs, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка обратного давления очереди актора, бюджета перезапусков супервизора и горячей миграции кода (Фронтир #15)"
  def verify_actor_supervision_and_hot_swap(
        actor_id,
        mailbox_depth,
        max_watermark,
        restarts,
        max_restarts,
        window_sec,
        from_vsn,
        to_vsn,
        compatible \\ true
      ) do
    v1 =
      case @gleam_otp.verify_mailbox_backpressure(
             to_string(actor_id),
             sanitize_int(mailbox_depth, 10),
             sanitize_int(max_watermark, 500)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_otp.verify_supervisor_restart_intensity(
             "SUP-" <> to_string(actor_id),
             sanitize_int(restarts, 0),
             sanitize_int(max_restarts, 5),
             sanitize_int(window_sec, 60)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_otp.verify_hot_code_upgrade_migration(
             to_string(actor_id),
             sanitize_int(from_vsn, 24),
             sanitize_int(to_vsn, 25),
             compatible == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка кинематики виртуальной сцепки, освобождения стрелки и М2М-клиринга самоходных вагонов (Фронтир #14)"
  def verify_convoy_platooning(
        convoy_speed,
        join_speed,
        gap_m,
        min_gap_m,
        clear_sec,
        margin_sec,
        headway_sec,
        saved_kwh,
        bonus_pct
      ) do
    v1 =
      case @gleam_convoy.verify_dynamic_tail_join_kinematics(
             sanitize_int(convoy_speed, 75),
             sanitize_int(join_speed, 75),
             sanitize_int(gap_m, 5),
             sanitize_int(min_gap_m, 3)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_convoy.verify_tail_peel_off_switch_clearance(
             sanitize_int(clear_sec, 10),
             sanitize_int(margin_sec, 5),
             sanitize_int(headway_sec, 25)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_convoy.verify_aerodynamic_slipstream_clearing(
             sanitize_int(saved_kwh, 300),
             sanitize_int(bonus_pct, 30)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка детерминизма шлюза BPMN 2.0, горизонта аннуитета и защиты перенесённого эффекта (Фронтир #13)"
  def verify_bpmn_and_annuity(
        gateway_id,
        branches,
        unhandled_timeouts,
        years_t,
        error_pct,
        max_err_pct,
        transferred_hs,
        reserve_hs
      ) do
    v1 =
      case @gleam_bpmn.verify_bpmn_gateway_determinism(
             to_string(gateway_id),
             sanitize_int(branches, 1),
             sanitize_int(unhandled_timeouts, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_bpmn.verify_annuity_lifecycle_horizon(
             sanitize_int(years_t, 5),
             sanitize_int(error_pct, 20),
             sanitize_int(max_err_pct, 60)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_bpmn.verify_transferred_economic_effect_shield(
             sanitize_int(transferred_hs, 100_000),
             sanitize_int(reserve_hs, 120_000)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #19: Проверка сверки подписанного и визового экземпляров, полноты Указателя рассылки и ролевого допуска RBAC"
  def verify_order_distribution_gate(
        doc_id,
        visa_hash,
        signed_hash,
        post_edits,
        recipients_count,
        mandatory_included,
        valid_routing_idx,
        is_restricted,
        min_rank,
        req_rank,
        ext_unverified
      ) do
    v1 =
      case @gleam_order_dist.verify_signed_and_visa_exemplar_match(
             to_string(doc_id),
             to_string(visa_hash),
             to_string(signed_hash),
             sanitize_int(post_edits, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_order_dist.verify_distribution_list_completeness(
             to_string(doc_id),
             sanitize_int(recipients_count, 1),
             mandatory_included == true,
             valid_routing_idx == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_order_dist.verify_restricted_access_recipient_gate(
             to_string(doc_id),
             is_restricted == true,
             sanitize_int(min_rank, 3),
             sanitize_int(req_rank, 3),
             sanitize_int(ext_unverified, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #20: Проверка инструктажа локомотивных бригад перед явкой, 72ч резервного ввода и квитирования ТРА станций"
  def verify_crew_briefing_tra_gate(
        telegram_id,
        requires_briefing,
        crew_briefed,
        deadline_expired,
        station_code,
        etso_online,
        hours_since_log,
        entered_in_arm,
        total_depots,
        acked_depots,
        tra_activated
      ) do
    v1 =
      case @gleam_crew_tra.verify_crew_briefing_before_yavka(
             to_string(telegram_id),
             requires_briefing == true,
             crew_briefed == true,
             deadline_expired == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_crew_tra.verify_offline_briefing_72h_sync(
             to_string(station_code),
             etso_online == true,
             sanitize_int(hours_since_log, 0),
             entered_in_arm == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_crew_tra.verify_tra_station_amendment_ack(
             to_string(station_code),
             sanitize_int(total_depots, 1),
             sanitize_int(acked_depots, 1),
             tra_activated == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #24: Проверка пакетов ФНС УПД 5.03 (ЕД-7-26/970@) + МЧД ЦПРР, шлюза АС B2B-Клиринг (ЕЛС субсчёт № 4.1) и контейнера МЭДО ФОИВ"
  def verify_medo_etran_mchd_clearing_gate(
        upd_doc_id,
        upd_fmt_x100,
        mchd_active,
        upd_rub,
        mchd_limit_rub,
        etran_doc_id,
        ukep_ok,
        els_balance_rub,
        etran_charge_rub,
        medo_packet_id,
        medo_passport,
        foiv_ukep,
        elapsed_days,
        deadline_days
      ) do
    v1 =
      case @gleam_medo_etran.verify_fns_upd970_and_cprr_mchd(
             to_string(upd_doc_id),
             sanitize_int(upd_fmt_x100, 503),
             mchd_active == true,
             sanitize_int(upd_rub, 240_000),
             sanitize_int(mchd_limit_rub, 300_000)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_medo_etran.verify_etran_els_prepay_and_ukep(
             to_string(etran_doc_id),
             ukep_ok == true,
             sanitize_int(els_balance_rub, 850_000),
             sanitize_int(etran_charge_rub, 195_000)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_medo_etran.verify_medo_foiv_envelope_and_sla(
             to_string(medo_packet_id),
             medo_passport == true,
             foiv_ukep == true,
             sanitize_int(elapsed_days, 5),
             sanitize_int(deadline_days, 15)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка ссылочной целостности и иерархии графа документов (CUI -> CIM -> IRS)"
  def verify_doc_graph(child_map, nil, _parent_broadcasted) do
    gleam_child = build_gleam_doc(child_map)

    case @gleam_graph.verify_parent_exists_and_approved(gleam_child, :none, false) do
      :none -> :ok
      {:some, v} -> {:quarantine, [format_violation(v)]}
    end
  end

  def verify_doc_graph(child_map, parent_map, parent_broadcasted, existing_children_sum \\ 0) do
    gleam_child = build_gleam_doc(child_map)
    gleam_parent = build_gleam_doc(parent_map)

    case @gleam_graph.verify_parent_exists_and_approved(gleam_child, {:some, gleam_parent}, parent_broadcasted) do
      {:some, v} ->
        {:quarantine, [format_violation(v)]}

      :none ->
        base_errs = @gleam_graph.verify_parent_child_consistency(gleam_parent, gleam_child)

        cum_errs =
          case @gleam_graph.verify_cumulative_children_budget(
                 gleam_parent,
                 sanitize_int(existing_children_sum, 0),
                 gleam_child
               ) do
            :none -> []
            {:some, cv} -> [cv]
          end

        case base_errs ++ cum_errs do
          [] -> :ok
          violations -> {:quarantine, Enum.map(violations, &format_violation/1)}
        end
    end
  end

  @doc "Проверка допустимости перехода состояния жизненного цикла документа через автомат Gleam"
  def verify_lifecycle_transition(from_atom, to_atom) do
    case @gleam_lifecycle.verify_state_transition(from_atom, to_atom) do
      :none -> :ok
      {:some, v} -> {:error, format_violation(v)}
    end
  end

  @doc "Проверка юридического удержания (Legal Hold) перед отзывом или изменением дела"
  def verify_legal_hold(doc_id, legal_hold_active, action \\ "revoke") do
    case @gleam_legal_hold.verify_not_under_legal_hold(
           to_string(doc_id),
           legal_hold_active == true,
           to_string(action)
         ) do
      :none -> :ok
      {:some, v} -> {:quarantine, [format_violation(v)]}
    end
  end

  @doc "Проверка мандатного допуска к грифу секретности и DLP-фильтра утечек"
  def verify_clearance_and_dlp(mandate_map, doc_map) do
    gleam_actor = encode_actor_kind(Map.get(mandate_map, :actor_kind, :human))
    classification = encode_classification(Map.get(doc_map, :classification, :internal_use))
    payload_text = inspect(Map.get(doc_map, :payload, %{}))

    c1 =
      case @gleam_dlp.verify_security_clearance(mandate_map.role, gleam_actor, classification) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    c2 =
      case @gleam_dlp.verify_dlp_no_sensitive_leaks(to_string(doc_map.title), payload_text) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case c1 ++ c2 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  defp encode_classification(:public_open), do: :public_open
  defp encode_classification("public_open"), do: :public_open
  defp encode_classification(:confidential_commercial), do: :confidential_commercial
  defp encode_classification("confidential_commercial"), do: :confidential_commercial
  defp encode_classification(:imperial_secret), do: :imperial_secret
  defp encode_classification("imperial_secret"), do: :imperial_secret
  defp encode_classification(_), do: :internal_use

  defp build_gleam_doc(doc_map) do
    gleam_payload = encode_payload(doc_map.payload)
    amount = sanitize_int(Map.get(doc_map, :amount_sesterces), 0)

    parent_opt =
      case Map.get(doc_map, :parent_doc_id) do
        nil -> :none
        "" -> :none
        pid -> {:some, to_string(pid)}
      end

    sla_opt =
      case Map.get(doc_map, :sla_policy) do
        %{ack_sla_hours: hrs, retention_years: yrs} ->
          {:some, {:record_sla_policy, sanitize_int(hrs, 24), sanitize_int(yrs, 10)}}

        _ ->
          :none
      end

    {:railway_document, to_string(doc_map.doc_id), to_string(doc_map.title), amount, gleam_payload, parent_opt, sla_opt}
  end

  defp sanitize_int(v, _default) when is_integer(v), do: v
  defp sanitize_int(v, _default) when is_float(v), do: trunc(v)

  defp sanitize_int(v, default) when is_binary(v) do
    case Integer.parse(v) do
      {num, _} -> num
      :error -> default
    end
  end

  defp sanitize_int(_, default), do: default

  defp encode_actor_kind(:human), do: :human_official
  defp encode_actor_kind(:human_official), do: :human_official

  defp encode_actor_kind({:ai_agent, sup_role, auto_limit}),
    do: {:digital_employee, sup_role, sanitize_int(auto_limit, 0)}

  defp encode_actor_kind({:digital_employee, sup_role, auto_limit}),
    do: {:digital_employee, sup_role, sanitize_int(auto_limit, 0)}

  defp encode_payload(%{type: :cui_capacity, corridor: c, util_pct: u, headway_min: h}) do
    {:cui_capacity_directive, to_string(c), sanitize_int(u, 0), sanitize_int(h, 0)}
  end

  defp encode_payload(%{type: :cim_consignment, cargo: c, axle_x10: a, is_rid: r, un_code: un}) do
    un_str = if is_nil(un), do: "", else: String.trim(to_string(un))
    un_opt = if un_str == "", do: :none, else: {:some, String.upcase(un_str)}
    {:cim_consignment_note, to_string(c), sanitize_int(a, 0), r == true, un_opt}
  end

  defp encode_payload(%{type: :irs_settlement, period: p, contract_max: m}) do
    {:irs_settlement_sheet, to_string(p), sanitize_int(m, 0)}
  end

  defp sign_canonical_sha256(frontier, gleam_mandate, gleam_doc, actor_kind, origin, vsn, fp) do
    canonical =
      :erlang.term_to_binary({frontier, gleam_mandate, gleam_doc, actor_kind, origin, vsn, fp})

    :crypto.hash(:sha256, canonical) |> Base.encode16(case: :lower)
  end

  @doc "Фронтир #25: Детерминированная проверка переключения Feature Flags, неотключаемости ядра и матрицы замещения И.О."
  def verify_admin_feature_governance_gate(
        toggle_id,
        core_disabled,
        toggled_by_ai,
        has_admin_sig,
        reason_chars,
        sub_active,
        has_mchd,
        p_rank,
        d_rank,
        same_person \\ false
      ) do
    v1 =
      case @gleam_admin_gov.verify_core_frontier_nonbypass(
             to_string(toggle_id),
             sanitize_int(core_disabled, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_admin_gov.verify_feature_toggle_dual_auth(
             to_string(toggle_id),
             toggled_by_ai == true,
             has_admin_sig == true,
             sanitize_int(reason_chars, 28)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_admin_gov.verify_substitution_mchd_continuity(
             to_string(toggle_id),
             sub_active == true,
             has_mchd == true,
             sanitize_int(p_rank, 4),
             sanitize_int(d_rank, 4),
             same_person == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #25: Детерминированная проверка непересечения интервалов отпусков и доступности И.О. V1-V3"
  def verify_vacation_overlap_gate(
        employee_id,
        req_start_day \\ 20,
        req_end_day \\ 30,
        existing_start_day \\ 1,
        existing_end_day \\ 10,
        deputy_on_vacation \\ false,
        has_deputy_assigned \\ true
      ) do
    case @gleam_admin_gov.verify_vacation_overlap_and_deputy_availability(
           to_string(employee_id),
           sanitize_int(req_start_day, 20),
           sanitize_int(req_end_day, 30),
           sanitize_int(existing_start_day, 1),
           sanitize_int(existing_end_day, 10),
           deputy_on_vacation == true,
           has_deputy_assigned == true
         ) do
      :none -> :ok
      {:some, v} -> {:quarantine, [format_violation(v)]}
    end
  end

  @doc "Фронтир #26: Проверка сроков хранения дел, протокола ЭПК перед уничтожением и сдачи годовых разделов описей в архив"
  def verify_archival_epk_destruction_gate(
        delo_index,
        elapsed_years,
        normative_years,
        is_permanent,
        act_id,
        epk_signed,
        open_resolutions,
        legal_hold,
        inventory_id,
        inventory_units,
        verified_units,
        archivist_ukep \\ true
      ) do
    v1 =
      case @gleam_archival_epk.verify_retention_expiry_before_destruction(
             to_string(delo_index),
             sanitize_int(elapsed_years, 11),
             sanitize_int(normative_years, 10),
             is_permanent == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_archival_epk.verify_epk_protocol_and_control_lock(
             to_string(act_id),
             epk_signed == true,
             sanitize_int(open_resolutions, 0),
             legal_hold == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_archival_epk.verify_archival_inventory_handover(
             to_string(inventory_id),
             sanitize_int(inventory_units, 48),
             sanitize_int(verified_units, 48),
             archivist_ukep == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка структурированного авторства без ручного форматирования (Zero-Formatting AST, Фронтир #28)"
  def verify_structured_authoring_sca_gate(
        doc_id,
        raw_style_tags,
        manual_layout_tokens,
        auto_populated,
        manual_overrides,
        agent_refs,
        unverified_refs,
        thesis_chars,
        decision_blocks
      ) do
    v1 =
      case @gleam_sca.verify_zero_manual_formatting(
             to_string(doc_id),
             sanitize_int(raw_style_tags, 0),
             sanitize_int(manual_layout_tokens, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_sca.verify_auto_template_envelope(
             to_string(doc_id),
             auto_populated == true,
             sanitize_int(manual_overrides, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_sca.verify_agent_reference_blocks(
             to_string(doc_id),
             sanitize_int(agent_refs, 3),
             sanitize_int(unverified_refs, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v4 =
      case @gleam_sca.verify_structured_authoring_gate(
             to_string(doc_id),
             sanitize_int(thesis_chars, 148),
             sanitize_int(decision_blocks, 2)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 ++ v4 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Проверка синхронной модели процесса ДО/ПОСЛЕ, радиуса поражения смежных процессов и Монте-Карло симуляции на рое 10M+ агентов (Фронтир #29)"
  def verify_monte_carlo_process_twin_gate(
        doc_id,
        models_built,
        unresolved_q,
        mutated_nodes,
        scanned_procs,
        unscanned_procs,
        sla_conflicts,
        mc_runs,
        p99_post_min,
        sla_limit_min,
        tail_prob_permille,
        max_prob_permille,
        concurrent_procs,
        active_agents,
        swarm_amp_x100,
        deadlocks
      ) do
    v1 =
      case @gleam_mc_twin.verify_process_twin_before_after_delta(
             to_string(doc_id),
             models_built == true,
             sanitize_int(unresolved_q, 0),
             sanitize_int(mutated_nodes, 3)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_mc_twin.verify_cross_process_blast_radius(
             to_string(doc_id),
             sanitize_int(scanned_procs, 14),
             sanitize_int(unscanned_procs, 0),
             sanitize_int(sla_conflicts, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_mc_twin.verify_monte_carlo_p99_tail_risk(
             to_string(doc_id),
             sanitize_int(mc_runs, 10_000),
             sanitize_int(p99_post_min, 185),
             sanitize_int(sla_limit_min, 240),
             sanitize_int(tail_prob_permille, 2),
             sanitize_int(max_prob_permille, 5)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v4 =
      case @gleam_mc_twin.verify_million_agent_swarm_stability(
             to_string(doc_id),
             sanitize_int(concurrent_procs, 1_450_000),
             sanitize_int(active_agents, 12_500_000),
             sanitize_int(swarm_amp_x100, 42),
             sanitize_int(deadlocks, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 ++ v4 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #30: Обратный стохастический синтезатор контрпредложений (P99, R_0, минимальный AST-diff) и 30-суточный прогноз волн нагрузки"
  def verify_counterfactual_patch_synthesizer_gate(
        doc_id,
        patches_cnt,
        p99_raw,
        p99_patched,
        sla_limit,
        raw_r0_x100,
        patched_r0_x100,
        dedup_ok,
        mutated_blocks,
        max_blocks,
        header_touched,
        style_injected,
        horizon_days,
        peak_rho_pct,
        day30_backlog
      ) do
    v1 =
      case @gleam_cps.verify_counterfactual_p99_convergence(
             to_string(doc_id),
             sanitize_int(patches_cnt, 3),
             sanitize_int(p99_raw, 318),
             sanitize_int(p99_patched, 172),
             sanitize_int(sla_limit, 240)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_cps.verify_counterfactual_swarm_r0_damping(
             to_string(doc_id),
             sanitize_int(raw_r0_x100, 135),
             sanitize_int(patched_r0_x100, 68),
             dedup_ok == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_cps.verify_minimal_semantic_ast_mutation(
             to_string(doc_id),
             sanitize_int(mutated_blocks, 1),
             sanitize_int(max_blocks, 2),
             sanitize_int(header_touched, 0),
             sanitize_int(style_injected, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v4 =
      case @gleam_cps.verify_time_travel_wave_30d_stability(
             to_string(doc_id),
             sanitize_int(horizon_days, 30),
             sanitize_int(peak_rho_pct, 74),
             sanitize_int(day30_backlog, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 ++ v4 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #31: Проверка 5 финансово-договорных векторов атак (Агрегатные лимиты против салями, BEC смена реквизитов, Taint-tracking вложений, Первичный реестр, Разделение агентов)"
  def verify_agent_threat_vectors_fin_bec_taint_gate(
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
      ) do
    v1 =
      case @gleam_atk_fin.verify_aggregate_period_counterparty_limits(
             to_string(agent_id),
             to_string(cp_id),
             sanitize_int(op_amt, 45_000),
             sanitize_int(ag_24h, 180_000),
             sanitize_int(ag_24h_lim, 300_000),
             sanitize_int(cp_30d, 1_200_000),
             sanitize_int(cp_30d_lim, 3_000_000),
             sanitize_int(ops_1h, 4),
             sanitize_int(max_ops_1h, 15)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_atk_fin.verify_counterparty_bank_inn_change_human_lock(
             to_string(cp_id),
             inn_chg == true,
             acct_chg == true,
             sanitize_int(days_chg, 45),
             sanitize_int(cool_days, 14),
             human_2fa == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_atk_fin.verify_taint_tracking_isolation(
             to_string(doc_id),
             has_untrusted == true,
             taint_recip == true,
             taint_amt == true,
             taint_perm == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v4 =
      case @gleam_atk_fin.verify_primary_source_registry_binding(
             to_string(doc_id),
             sanitize_int(llm_amt, 45_000),
             sanitize_int(reg_amt, 45_000),
             to_string(llm_inn),
             to_string(reg_inn),
             reg_ok == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v5 =
      case @gleam_atk_fin.verify_dual_agent_model_and_key_separation(
             to_string(agent_id),
             to_string(verifier_id),
             to_string(draft_key),
             to_string(verif_key),
             to_string(draft_mod),
             to_string(verif_mod)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 ++ v4 ++ v5 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #32: Проверка 5 операционно-правовых векторов атак (Kill-Switch/Circuit Breaker, Temporal Validity, 152-ФЗ контур данных и вынос ПДн из Меркла, Защита от ритуальной подписи, Fail-Closed и Nonce Anti-Replay)"
  def verify_agent_threat_vectors_ops_152fz_failclosed_gate(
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
      ) do
    v6 =
      case @gleam_atk_ops.verify_kill_switch_and_circuit_breaker(
             to_string(agent_id),
             mchd_rev == true,
             cb_open == true,
             sanitize_int(rej_perm, 12),
             sanitize_int(max_rej, 50),
             sanitize_int(zscore_x10, 14)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v7 =
      case @gleam_atk_ops.verify_temporal_rule_validity(
             to_string(doc_id),
             sanitize_int(op_unix, 1_763_420_000),
             sanitize_int(eff_from, 1_735_689_600),
             sanitize_int(eff_until, 1_798_761_600),
             sanitize_int(eval_vsn, 36),
             sanitize_int(act_vsn, 36)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v8 =
      case @gleam_atk_ops.verify_data_contour_and_fz152_offchain_pii(
             to_string(doc_id),
             sanitize_int(sens_lvl, 2),
             sanitize_int(mod_tier, 0),
             raw_pii_merkle == true,
             erasable_pii == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v9 =
      case @gleam_atk_ops.verify_anti_ritual_human_signature(
             to_string(signer_id),
             sanitize_int(batch_cnt, 3),
             sanitize_int(max_batch, 5),
             sanitize_int(dwell_sec, 48),
             sanitize_int(min_dwell, 30),
             sanitize_int(high_risk_cnt, 0),
             spot_ok == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v10 =
      case @gleam_atk_ops.verify_fail_closed_and_nonce_anti_replay(
             to_string(req_id),
             health_ok == true,
             synced_ok == true,
             nonce_seen == true,
             sanitize_int(age_sec, 4),
             sanitize_int(ttl_sec, 60)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v6 ++ v7 ++ v8 ++ v9 ++ v10 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #27: Проверка визуального Redline-Diff SMART-параметров, иерархии дерева поручений «Матрёшка резолюций» и конструктора маршрутов согласования"
  def verify_edms_ux_redline_hierarchy_gate(
        doc_id,
        editor_rev,
        unack_deltas,
        diff_inspected,
        parent_res_id,
        parent_dl,
        child_dl,
        head_execs,
        load_pct,
        route_code,
        steps_cnt,
        has_legal,
        self_sign,
        dup_cycles \\ 0
      ) do
    v1 =
      case @gleam_ux_redline.verify_redline_diff_smart_delta_lock(
             to_string(doc_id),
             sanitize_int(editor_rev, 2),
             sanitize_int(unack_deltas, 0),
             diff_inspected == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_ux_redline.verify_matryoshka_resolution_hierarchy(
             to_string(parent_res_id),
             sanitize_int(parent_dl, 24),
             sanitize_int(child_dl, 18),
             sanitize_int(head_execs, 1),
             sanitize_int(load_pct, 64)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_ux_redline.verify_dynamic_route_builder_sod(
             to_string(route_code),
             sanitize_int(steps_cnt, 4),
             has_legal == true,
             self_sign == true,
             sanitize_int(dup_cycles, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Фронтир #27 (Релиз v42.0.0): Проверка научного бюджета внимания экрана (Коуэн 4±1, Хик, Уикенс SEEV, Вейзер-Браун Calm Ratio >= 70%)"
  def verify_cognitive_attention_budget_ui_gate(
        screen_id \\ "WORKSPACE-CALM-V42",
        visible_chunks \\ 4,
        max_chunks \\ 4,
        au_used \\ 72,
        max_au \\ 100,
        primary_choices \\ 3,
        max_choices \\ 4,
        uncollapsed_buttons \\ 3,
        salience_badges \\ 0,
        active_violations \\ 0,
        rainbow_cards \\ 0,
        doc_viewport_pct \\ 78,
        min_doc_pct \\ 70,
        contours_in_periphery \\ true
      ) do
    u1 =
      case @gleam_ux_redline.verify_cowan_working_memory_chunk_cap(
             to_string(screen_id),
             sanitize_int(visible_chunks, 4),
             sanitize_int(max_chunks, 4),
             sanitize_int(au_used, 72),
             sanitize_int(max_au, 100)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    u2 =
      case @gleam_ux_redline.verify_hick_choice_entropy_bound(
             to_string(screen_id),
             sanitize_int(primary_choices, 3),
             sanitize_int(max_choices, 4),
             sanitize_int(uncollapsed_buttons, 3)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    u3 =
      case @gleam_ux_redline.verify_seev_salience_discipline(
             to_string(screen_id),
             sanitize_int(salience_badges, 0),
             sanitize_int(active_violations, 0),
             sanitize_int(rainbow_cards, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    u4 =
      case @gleam_ux_redline.verify_calm_document_to_chrome_ratio(
             to_string(screen_id),
             sanitize_int(doc_viewport_pct, 78),
             sanitize_int(min_doc_pct, 70),
             contours_in_periphery == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case u1 ++ u2 ++ u3 ++ u4 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc """
  Верификация 20-летней живучести информационной базы во Фронтире #7 (`archival_package_frontier.gleam`, Релиз v44.0.0):
  1) `OAIS-BITEMPORAL-SQL2011-AS-OF` (Valid Time x Transaction Time без перезаписи на месте);
  2) `AI-EPHEMERAL-VECTOR-EPOCH-ISOLATION` (изоляция сменного векторного индекса 1-3 года от вечного ядра);
  3) `OAIS-20YR-SELF-DESCRIBING-CAPSULE` (самоописываемая капсула ISO 14721:2025 без закрытых блобов).
  """
  def verify_longevity_20yr_gate(
        record_id \\ "AST-NORM-2026-101",
        valid_from_unix \\ 1_700_000_000,
        valid_to_unix \\ 1_800_000_000,
        query_valid_unix \\ 1_750_000_000,
        tx_recorded_at_unix \\ 1_700_000_100,
        tx_superseded_at_unix \\ 0,
        query_tx_unix \\ 1_750_000_000,
        destructive_in_place_update \\ false,
        query_model_epoch_id \\ 4,
        index_model_epoch_id \\ 4,
        vector_written_to_immutable_log \\ false,
        ast_node_sha256_linked \\ true,
        has_canonical_ast_blocks \\ true,
        has_embedded_representation_schema \\ true,
        has_merkle_provenance_chain \\ true,
        proprietary_binary_blobs_count \\ 0
      ) do
    v1 =
      case @gleam_oais.verify_bitemporal_valid_and_tx_window(
             to_string(record_id),
             sanitize_int(valid_from_unix, 1_700_000_000),
             sanitize_int(valid_to_unix, 1_800_000_000),
             sanitize_int(query_valid_unix, 1_750_000_000),
             sanitize_int(tx_recorded_at_unix, 1_700_000_100),
             sanitize_int(tx_superseded_at_unix, 0),
             sanitize_int(query_tx_unix, 1_750_000_000),
             destructive_in_place_update == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v2 =
      case @gleam_oais.verify_ephemeral_vector_index_isolation(
             "VEC-IDX-" <> to_string(record_id),
             sanitize_int(query_model_epoch_id, 4),
             sanitize_int(index_model_epoch_id, 4),
             vector_written_to_immutable_log == true,
             ast_node_sha256_linked == true
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    v3 =
      case @gleam_oais.verify_oais_self_describing_20yr_capsule(
             "AIP-20YR-" <> to_string(record_id),
             has_canonical_ast_blocks == true,
             has_embedded_representation_schema == true,
             has_merkle_provenance_chain == true,
             sanitize_int(proprietary_binary_blobs_count, 0)
           ) do
        :none -> []
        {:some, v} -> [format_violation(v)]
      end

    case v1 ++ v2 ++ v3 do
      [] -> :ok
      errs -> {:quarantine, errs}
    end
  end

  @doc "Асимметричная криптоподпись Ed25519 (RFC 8032) на базе :crypto OTP 27 с серверным секретом (без вывода ключа из публичного mandate_id)"
  def sign_and_verify_ed25519(message_digest, signer_context) do
    master_secret = signing_master_secret()
    priv_seed = :crypto.mac(:hmac, :sha256, master_secret, "ED25519-SIGNER-V2|" <> to_string(signer_context))
    {pub_key, priv_key} = :crypto.generate_key(:eddsa, :ed25519, priv_seed)
    signature = :crypto.sign(:eddsa, :none, message_digest, [priv_key, :ed25519])
    verified = :crypto.verify(:eddsa, :none, message_digest, signature, [pub_key, :ed25519])

    {
      Base.encode16(signature, case: :lower),
      Base.encode16(pub_key, case: :lower),
      verified
    }
  end

  defp signing_master_secret do
    case System.get_env("FRONTIERDOC_SIGNING_MASTER_KEY") do
      key when is_binary(key) and byte_size(key) >= 16 ->
        key

      _ ->
        case :persistent_term.get({__MODULE__, :ephemeral_signing_secret}, nil) do
          nil ->
            secret = :crypto.strong_rand_bytes(32)
            :persistent_term.put({__MODULE__, :ephemeral_signing_secret}, secret)
            secret

          secret ->
            secret
        end
    end
  end

  defp mint_gleam_opaque_permit(doc_id, canonical_fp, pub_key_hex) do
    draft_tok = @gleam_opaque.init_draft_token(to_string(doc_id), to_string(canonical_fp))

    with {:ok, pre_tok} <- @gleam_opaque.promote_to_prechecked(draft_tok),
         {:ok, permit} <- @gleam_opaque.issue_opaque_permit(pre_tok, 0, pub_key_hex) do
      {:ok, @gleam_opaque.permit_id(permit)}
    else
      _ -> {:error, :permit_mint_failed}
    end
  end

  defp format_violation(tuple) do
    norm = elem(tuple, tuple_size(tuple) - 1)
    {:normative_ref, reg_code, clause, desc} = norm

    %{
      violation_type: elem(tuple, 0),
      regulation_code: reg_code,
      clause: clause,
      description: desc
    }
  end
end
