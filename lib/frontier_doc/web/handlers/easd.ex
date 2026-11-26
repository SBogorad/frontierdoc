defmodule FrontierDoc.Web.Handlers.Easd do
  @moduledoc """
  Контур «Открытая СЭД» и РМР (Фронтиры №18, №21, №26, №27, №28 и Слой II
  `EdmsCoreServices`): турникет РК перед подписью, турникет рассылки,
  SMART-распоряжения, архив ЭПК, инструктаж бригад, redline-иерархия,
  структурированное авторство и базовые сервисы СЭД.

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 3 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов. Значения по
  умолчанию — демонстрационные, переносятся дословно.
  """
  import Plug.Conn, only: [fetch_query_params: 1]
  import FrontierDoc.Web.RouterHelpers

  @doc "GET /api/easd/workflow — обязательные реквизиты РК и редактора перед подписью."
  def workflow(conn) do
    conn = fetch_query_params(conn)

    params = %{
      rk_number: Map.get(conn.query_params, "rk_number", "РК-РАСП-2026-SLA-ORD"),
      body_text_chars: parse_int(Map.get(conn.query_params, "body_chars"), 420),
      min_body_chars: parse_int(Map.get(conn.query_params, "min_chars"), 40),
      addressees_count: parse_int(Map.get(conn.query_params, "addressees"), 3),
      editor_revision: parse_int(Map.get(conn.query_params, "revision"), 2),
      collected_visas_count: parse_int(Map.get(conn.query_params, "collected_visas"), 4),
      required_visas_count: parse_int(Map.get(conn.query_params, "required_visas"), 4),
      unresolved_remarks_count: parse_int(Map.get(conn.query_params, "remarks"), 0),
      instruction_id: Map.get(conn.query_params, "instruction_id", "ПОРУЧ-Открытая СЭД-709-1"),
      has_responsible_executor: Map.get(conn.query_params, "has_executor", "true") != "false",
      deadline_hours: parse_int(Map.get(conn.query_params, "deadline_h"), 24),
      execution_report_chars: parse_int(Map.get(conn.query_params, "report_chars"), 85)
    }

    res = FrontierDoc.EASD.EasdWorkflowEngine.evaluate_easd_workflow(params)
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/distribution_gate — турникет рассылки: хэши экземпляров, получатели, уровень доступа."
  def distribution_gate(conn) do
    conn = fetch_query_params(conn)

    params = %{
      doc_id: Map.get(conn.query_params, "doc_id", "РАСП-2026-SLA-ORD"),
      visa_exemplar_hash: Map.get(conn.query_params, "visa_hash", "GOST3411-STREEBOG256-9F86D081884C7D65"),
      signed_exemplar_hash: Map.get(conn.query_params, "signed_hash", "GOST3411-STREEBOG256-9F86D081884C7D65"),
      post_visa_edits_count: parse_int(Map.get(conn.query_params, "post_edits"), 0),
      recipient_units_count: parse_int(Map.get(conn.query_params, "recipients"), 6),
      mandatory_units_included: Map.get(conn.query_params, "mandatory", "true") != "false",
      has_valid_routing_index: Map.get(conn.query_params, "routing_idx", "true") != "false",
      is_restricted_access: Map.get(conn.query_params, "restricted", "true") != "false",
      min_recipient_clearance_rank: parse_int(Map.get(conn.query_params, "min_rank"), 3),
      required_clearance_rank: parse_int(Map.get(conn.query_params, "req_rank"), 3),
      external_unverified_recipients: parse_int(Map.get(conn.query_params, "ext_unverified"), 0)
    }

    res = FrontierDoc.EASD.OrderDistributionEngine.evaluate_distribution_gate(params)
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/smart_normative — SMART-распоряжения: каскад замещения, извлечение параметров, перекрёстные ссылки."
  def smart_normative(conn) do
    conn = fetch_query_params(conn)

    params = %{
      new_doc_id: Map.get(conn.query_params, "new_doc_id", "РАСП-ДИРЕКЦИЯ-ВОСТОК-2026-805/р"),
      replaces_existing_doc: Map.get(conn.query_params, "replaces_existing", "true") != "false",
      old_doc_still_active: Map.get(conn.query_params, "old_active", "false") == "true",
      superseded_archived: Map.get(conn.query_params, "superseded_archived", "true") != "false",
      station_or_metric_code: Map.get(conn.query_params, "metric_code", "СТ-УЖУР-ОЦ2-НОРМАТИВ"),
      text_param_x10: parse_int(Map.get(conn.query_params, "text_param_x10"), 805),
      json_param_x10: parse_int(Map.get(conn.query_params, "json_param_x10"), 805),
      total_cross_refs: parse_int(Map.get(conn.query_params, "total_refs"), 4),
      revoked_cross_refs_count: parse_int(Map.get(conn.query_params, "revoked_refs"), 0)
    }

    res = FrontierDoc.EASD.SmartNormativeDagEngine.evaluate_smart_normative_dag(params)
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/archival_epk — экспертиза ценности, опись и акт о выделении к уничтожению (Фронтир №26)."
  def archival_epk(conn) do
    conn = fetch_query_params(conn)

    params = %{
      delo_index: Map.get(conn.query_params, "delo_index", "02-11 (Телеграммы по безопасности движения 2020 г.)"),
      elapsed_retention_years: parse_int(Map.get(conn.query_params, "elapsed_years"), 6),
      normative_retention_years: parse_int(Map.get(conn.query_params, "normative_years"), 5),
      is_permanent_storage: Map.get(conn.query_params, "permanent", "false") == "true",
      act_id: Map.get(conn.query_params, "act_id", "АКТ-УНИЧТ-Дирекция-Восток-2026-019"),
      epk_protocol_signed: Map.get(conn.query_params, "epk_signed", "true") != "false",
      open_control_resolutions: parse_int(Map.get(conn.query_params, "open_resolutions"), 0),
      legal_hold_active: Map.get(conn.query_params, "legal_hold", "false") == "true",
      inventory_id: Map.get(conn.query_params, "inventory_id", "ОПИСЬ-ПОСТ-01-04-2026"),
      inventory_units_count: parse_int(Map.get(conn.query_params, "units_count"), 48),
      verified_hash_units_count: parse_int(Map.get(conn.query_params, "verified_units"), 48),
      archivist_ukep_signed: Map.get(conn.query_params, "archivist_ukep", "true") != "false"
    }

    res = FrontierDoc.EASD.ArchivalDispositionEngine.evaluate_archival_disposition(params)
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/crew_briefing — инструктаж бригад и ТРА (Фронтир №19)."
  def crew_briefing(conn) do
    conn = fetch_query_params(conn)

    params = %{
      telegram_id: Map.get(conn.query_params, "telegram_id", "ТЛГ-ЦД-ИНСТР-1346"),
      requires_briefing: Map.get(conn.query_params, "requires_briefing", "true") != "false",
      crew_briefed_ack: Map.get(conn.query_params, "crew_briefed", "true") != "false",
      deadline_expired: Map.get(conn.query_params, "deadline_expired", "false") == "true",
      station_code: Map.get(conn.query_params, "station_code", "СТ-УЖУР-ОЦ-2"),
      etso_online: Map.get(conn.query_params, "etso_online", "true") != "false",
      hours_since_paper_log: parse_int(Map.get(conn.query_params, "hours_log"), 12),
      entered_in_arm: Map.get(conn.query_params, "entered_arm", "true") != "false",
      total_attached_depots: parse_int(Map.get(conn.query_params, "total_depots"), 4),
      acked_depots: parse_int(Map.get(conn.query_params, "acked_depots"), 4),
      tra_activated: Map.get(conn.query_params, "tra_activated", "true") != "false"
    }

    res = FrontierDoc.EASD.CrewBriefingTraEngine.evaluate_crew_briefing_tra(params)
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/ux_redline_hierarchy — redline-различия, матрёшка дедлайнов, SOD-ацикличность маршрута (Фронтир №27)."
  def ux_redline_hierarchy_get(conn) do
    res = FrontierDoc.Easd.EdmsUxRedlineHierarchyEngine.evaluate(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  @doc "POST /api/easd/ux_redline_hierarchy."
  def ux_redline_hierarchy_post(conn) do
    res = FrontierDoc.Easd.EdmsUxRedlineHierarchyEngine.evaluate(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/structured_authoring — структурированное авторство без ручного форматирования (Фронтир №28)."
  def structured_authoring_get(conn) do
    conn = fetch_query_params(conn)
    res = FrontierDoc.EASD.SemanticTemplateEngine.evaluate_structured_authoring(conn.query_params)
    json_resp(conn, 200, res)
  end

  @doc "POST /api/easd/structured_authoring."
  def structured_authoring_post(conn) do
    res = FrontierDoc.EASD.SemanticTemplateEngine.evaluate_structured_authoring(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  @doc "GET /api/easd/core_services — Слой II: лист ознакомления, штрих-код ГОСТ, протоколы, разногласия."
  def core_services_get(conn) do
    res = FrontierDoc.Easd.EdmsCoreServices.evaluate_service(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  @doc "POST /api/easd/core_services."
  def core_services_post(conn) do
    res = FrontierDoc.Easd.EdmsCoreServices.evaluate_service(conn.body_params || %{})
    json_resp(conn, 200, res)
  end
end
