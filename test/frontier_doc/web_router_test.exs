defmodule FrontierDoc.WebRouterTest do
  use ExUnit.Case, async: false
  use Plug.Test
  alias FrontierDoc.Web.Router

  @opts Router.init([])

  test "GET / перенаправляет 302 на /app" do
    conn = conn(:get, "/") |> Router.call(@opts)
    assert conn.status == 302
    assert get_resp_header(conn, "location") == ["/app"]
    assert get_resp_header(conn, "cache-control") == ["no-cache"]
    assert conn.resp_body == ""
  end

  test "POST /api/agent/draft запускает цикл самоисправления черновика через ядро Gleam" do
    payload = %{
      "role_id" => "caesar",
      "instruction" => "Срочно пропустить состав с загрузкой 94% и интервалом 2 минуты на 220 тыс"
    }

    conn =
      conn(:post, "/api/agent/draft", Jason.encode!(payload))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert conn.status == 200
    resp = Jason.decode!(conn.resp_body)
    assert resp["result"] == "ready_for_signature"
    assert resp["data"]["attempts_used"] == 2
  end

  test "POST /api/dispatch, POST /api/acknowledge и POST /api/revoke управляют жизненным циклом и каскадным DAG" do
    dispatch_payload = %{
      "role_id" => "caesar",
      "actor_kind" => "human",
      "doc_id" => "WEB-DOC-777",
      "title" => "Веб-приказ на выделение нитки графика Рим — Галлия",
      "amount_sesterces" => 210_000,
      "doc_type" => "cui_capacity",
      "corridor" => "Via Cassia",
      "util_pct" => 74,
      "headway_min" => 5,
      "evectio_valid" => true,
      "target_units" => ["PROV-GALLIA", "PROV-SYRIA"]
    }

    conn1 =
      conn(:post, "/api/dispatch", Jason.encode!(dispatch_payload))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert conn1.status == 200
    resp1 = Jason.decode!(conn1.resp_body)
    assert resp1["result"] == "broadcasted"

    ack_payload = %{
      "doc_id" => "WEB-DOC-777",
      "role_id" => "gallia",
      "status" => "acknowledged",
      "note" => "Принято легатом Брутом через веб-интерфейс"
    }

    conn2 =
      conn(:post, "/api/acknowledge", Jason.encode!(ack_payload))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert conn2.status == 200
    resp2 = Jason.decode!(conn2.resp_body)
    assert resp2["document"]["deliveries"]["PROV-GALLIA"]["status"] == "acknowledged"
  end

  test "POST /api/dispatch с actor_kind=ai_agent отдаёт валидный JSON, а не 500" do
    payload = %{
      "role_id" => "caesar",
      "actor_kind" => "ai_agent",
      "doc_id" => "WEB-DOC-AI-JSON",
      "title" => "Черновик цифрового референта без юридической силы",
      "amount_sesterces" => 150_000,
      "evectio_valid" => true,
      "target_units" => ["PROV-GALLIA"]
    }

    conn =
      conn(:post, "/api/dispatch", Jason.encode!(payload))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    refute conn.status == 500, "кортеж {:ai_agent, ...} ушёл в Jason.encode!: #{conn.resp_body}"
    assert conn.status in [200, 403, 422]
    resp = Jason.decode!(conn.resp_body)
    assert is_map(resp)
    assert is_map(resp["document"])
    assert resp["document"]["mandate"]["actor_kind"] == "ai_agent"
  end

  test "GET /api/ocel2 экспортирует объектно-центричный граф событий OCEL 2.0 с хешами Меркла без висячих ссылок" do
    conn = conn(:get, "/api/ocel2") |> Router.call(@opts)
    assert conn.status == 200
    ocel = Jason.decode!(conn.resp_body)
    assert ocel["ocelVersion"] == "2.0"
    assert is_list(ocel["objectTypes"])
    assert is_list(ocel["events"])

    object_ids = MapSet.new(ocel["objects"], & &1["id"])

    for evt <- ocel["events"], rel <- evt["relationships"] do
      assert MapSet.member?(object_ids, rel["objectId"])
    end
  end

  test "GET /api/simulate выполняет DES-симуляцию SLA квитирования, кворума и остатка бюджетов DAG" do
    conn = conn(:get, "/api/simulate") |> Router.call(@opts)
    assert conn.status == 200
    sim = Jason.decode!(conn.resp_body)
    assert is_list(sim["workflow_simulations"])
    assert is_list(sim["dag_budget_ledgers"])
  end

  test "GET /api/federation/sync возвращает федеративный манифест корней Меркла по 6 узлам СЭД" do
    conn = conn(:get, "/api/federation/sync") |> Router.call(@opts)
    assert conn.status == 200
    fed = Jason.decode!(conn.resp_body)
    assert fed["federation_protocol"] == "FRONTIER-FED-CLEARING-v10"
    assert length(fed["nodes"]) == 6
  end

  test "GET /llms.txt и GET /openapi.json отдают машиночитаемый контекст v25 для ИИ-агентов и фаззинга Schemathesis" do
    conn_llms = conn(:get, "/llms.txt") |> Router.call(@opts)
    assert conn_llms.status == 200
    assert conn_llms.resp_body =~ "FrontierDoc"
    assert conn_llms.resp_body =~ "/api/easd/workflow"

    conn_oas = conn(:get, "/openapi.json") |> Router.call(@opts)
    assert conn_oas.status == 200
    oas = Jason.decode!(conn_oas.resp_body)
    assert oas["openapi"] == "3.1.0"
    assert Map.has_key?(oas["paths"], "/api/dispatch")
    assert Map.has_key?(oas["paths"], "/api/easd/workflow")
    assert Map.has_key?(oas["paths"], "/api/easd/distribution_gate")
    assert Map.has_key?(oas["paths"], "/api/easd/crew_briefing")
    assert Map.has_key?(oas["paths"], "/api/easd/smart_normative")
    assert Map.has_key?(oas["paths"], "/api/workload/feasibility")
    assert Map.has_key?(oas["paths"], "/api/workload/goal_seek")
    assert Map.has_key?(oas["paths"], "/api/edo/medo_etran_clearing")
    assert Map.has_key?(oas["paths"], "/api/events/stream")
  end

  test "GET /api/cqrs/stream выполняет Event Sourcing проекцию агрегатов и поддерживает параметр up_to_seq" do
    conn = conn(:get, "/api/cqrs/stream?up_to_seq=2") |> Router.call(@opts)
    assert conn.status == 200
    cqrs = Jason.decode!(conn.resp_body)
    assert cqrs["replayed_up_to_seq"] == 2
    assert is_list(cqrs["aggregates"])
  end

  test "GET /api/iot/atomvm, GET /api/enterprise/sap_sandbox и GET /api/easd/workflow проверяют Фронтиры #16, #17 и #18" do
    conn16 = conn(:get, "/api/iot/atomvm") |> Router.call(@opts)
    assert conn16.status == 200
    r16 = Jason.decode!(conn16.resp_body)
    assert r16["frontier_16_status"] == "ok"

    conn17 = conn(:get, "/api/enterprise/sap_sandbox") |> Router.call(@opts)
    assert conn17.status == 200
    r17 = Jason.decode!(conn17.resp_body)
    assert r17["frontier_17_status"] == "ok"

    conn18 = conn(:get, "/api/easd/workflow") |> Router.call(@opts)
    assert conn18.status == 200
    r18 = Jason.decode!(conn18.resp_body)
    assert r18["frontier_18_status"] == "ok"

    conn19 = conn(:get, "/api/easd/distribution_gate") |> Router.call(@opts)
    assert conn19.status == 200
    r19 = Jason.decode!(conn19.resp_body)
    assert r19["frontier_19_status"] == "ok"

    conn20 = conn(:get, "/api/easd/crew_briefing") |> Router.call(@opts)
    assert conn20.status == 200
    r20 = Jason.decode!(conn20.resp_body)
    assert r20["frontier_20_status"] == "ok"

    conn21 = conn(:get, "/api/easd/smart_normative") |> Router.call(@opts)
    assert conn21.status == 200
    r21 = Jason.decode!(conn21.resp_body)
    assert r21["frontier_21_status"] == "ok"

    conn22 = conn(:get, "/api/workload/feasibility") |> Router.call(@opts)
    assert conn22.status == 200
    r22 = Jason.decode!(conn22.resp_body)
    assert r22["frontier_22_status"] == "ok"

    conn23 = conn(:get, "/api/workload/goal_seek") |> Router.call(@opts)
    assert conn23.status == 200
    r23 = Jason.decode!(conn23.resp_body)
    assert r23["frontier_23_status"] == "ok"

    conn24 = conn(:get, "/api/edo/medo_etran_clearing") |> Router.call(@opts)
    assert conn24.status == 200
    r24 = Jason.decode!(conn24.resp_body)
    assert r24["frontier_24_status"] == "ok"

    conn_sse = conn(:get, "/api/events/stream") |> Router.call(@opts)
    assert conn_sse.status == 200
    assert String.contains?(conn_sse.resp_body, "EDMS_SYNC_FRAME")
  end

  test "GET /api/admin/governance, POST /api/admin/feature_flags (Frontier #25) and GET /api/easd/archival_epk (Frontier #26)" do
    conn1 = conn(:get, "/api/admin/governance") |> FrontierDoc.Web.Router.call(@opts)
    assert conn1.status == 200
    r25 = Jason.decode!(conn1.resp_body)
    assert r25["frontier_25_status"] == "ok"

    conn2 =
      conn(:post, "/api/admin/feature_flags", %{
        "toggle_id" => "FF-CORE-CONSTITUTIONAL-GUARD",
        "core_mandatory_frontiers_disabled" => 1
      })
      |> FrontierDoc.Web.Router.call(@opts)

    assert conn2.status == 200
    r25_block = Jason.decode!(conn2.resp_body)
    assert r25_block["status"] == "blocked"

    conn26 = conn(:get, "/api/easd/archival_epk") |> FrontierDoc.Web.Router.call(@opts)
    assert conn26.status == 200
    r26 = Jason.decode!(conn26.resp_body)
    assert r26["frontier_26_status"] == "ok"
  end

  test "GET and POST /api/easd/ux_redline_hierarchy verify Frontier #27" do
    conn1 = conn(:get, "/api/easd/ux_redline_hierarchy") |> FrontierDoc.Web.Router.call(@opts)
    assert conn1.status == 200

    conn2 =
      conn(:post, "/api/easd/ux_redline_hierarchy", %{
        "doc_id" => "РАСП-ДИРЕКЦИЯ-ВОСТОК-2026-805/р",
        "editor_revision" => 2,
        "unacknowledged_smart_deltas" => 2,
        "redline_diff_inspected" => false
      })
      |> FrontierDoc.Web.Router.call(@opts)

    assert conn2.status == 200
  end

  test "GET and POST /api/easd/structured_authoring (#28), /api/simulation/monte_carlo_twin (#29), and /api/simulation/counterfactual_patch (#30)" do
    c28 = conn(:get, "/api/easd/structured_authoring") |> FrontierDoc.Web.Router.call(@opts)
    assert c28.status == 200
    r28 = Jason.decode!(c28.resp_body)
    assert r28["frontier_28_status"] == "ok"

    c29 = conn(:get, "/api/simulation/monte_carlo_twin") |> FrontierDoc.Web.Router.call(@opts)
    assert c29.status == 200
    r29 = Jason.decode!(c29.resp_body)
    assert r29["frontier_29_status"] == "ok"

    c30 = conn(:get, "/api/simulation/counterfactual_patch") |> FrontierDoc.Web.Router.call(@opts)
    assert c30.status == 200
    r30 = Jason.decode!(c30.resp_body)
    assert r30["frontier_30_status"] == "ok"
  end

  test "GET and POST /api/easd/core_services verify M1-M5 docx, V1-V5 vacations, 3-Tier DB and Golden Corpus" do
    conn1 = conn(:get, "/api/easd/core_services") |> FrontierDoc.Web.Router.call(@opts)
    assert conn1.status == 200
    body1 = Jason.decode!(conn1.resp_body)
    assert body1["meetings_module_m1_m5"]["frontier_18_meeting_gate"] == "ok"
    assert body1["meetings_module_m1_m5"]["docx_export_m5"]["size_bytes"] > 200

    # sha256_fixity обязан зависеть только от содержимого. До фикса :zip.create/3
    # штамповал текущее время DOS (шаг 2 с), и повторная сборка того же документа
    # давала другой хеш — «фиксация неизменности», которая менялась от секунды
    # к секунде (поймано прямым вызовом: два экспорта с паузой 2.6 с -> разные).
    #
    # Два HTTP-запроса подряд покрывали бы это ЛОЖНО ЗЕЛЁНЫМ: оба попадают в одно
    # двухсекундное окно DOS. Проверено — тест без фикса проходил. Поэтому шагаем
    # через границу окна: 2.2 с гарантируют смену штампа при старом поведении.
    fixity_one = body1["meetings_module_m1_m5"]["docx_export_m5"]["sha256_fixity"]
    assert String.length(fixity_one) == 64
    Process.sleep(2200)
    conn_again = conn(:get, "/api/easd/core_services") |> FrontierDoc.Web.Router.call(@opts)
    fixity_two = Jason.decode!(conn_again.resp_body)["meetings_module_m1_m5"]["docx_export_m5"]["sha256_fixity"]

    assert fixity_one == fixity_two,
           "sha256_fixity нестабилен: #{fixity_one} != #{fixity_two} (документ один и тот же)"

    assert body1["vacations_module_v1_v5"]["frontier_25_vacation_gate"] == "ok"
    assert body1["database_architecture_3tier"]["safe_binary_to_term_enforced"] == true

    conn2 =
      conn(:post, "/api/easd/core_services", %{"doc_id" => "DIR-UIC406-709-A"})
      |> FrontierDoc.Web.Router.call(@opts)

    assert conn2.status == 200
  end

  test "GET /api/meetings отдаёт метрики М6 и обезличенные грейды участников" do
    conn = conn(:get, "/api/meetings?elapsed_seconds=600&reglament_seconds=1800") |> Router.call(@opts)

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)

    assert body["reglament_seconds"] == 1800
    assert body["elapsed_seconds"] == 600
    assert body["burn_rate_per_min_rub"] == 1_768
    assert body["current_cost_rub"] == 17_683
    assert body["overtime"] == false
    assert is_nil(body["linked_resolutions_effect_rub"])
    assert is_nil(body["meeting_roi"])

    for participant <- body["participants"] do
      assert is_binary(participant["grade_code"])
      assert String.starts_with?(participant["pii_token"], "PII-TOKEN-")
      refute Map.has_key?(participant, "salary_rub")
      refute Map.has_key?(participant, "personal_salary_rub")
    end
  end

  test "GET /api/meetings фиксирует переработку и ROI по эффекту резолюций" do
    url = "/api/meetings?elapsed_seconds=1801&reglament_seconds=1800&linked_resolutions_effect_rub=50000"
    body = conn(:get, url) |> Router.call(@opts) |> Map.get(:resp_body) |> Jason.decode!()

    assert body["overtime"] == true
    assert body["elapsed_seconds"] == 1801
    assert is_float(body["meeting_roi"])
    assert body["linked_resolutions_effect_rub"] == 50_000
  end

  test "GET /api/meetings/preflight документирует параметры и форму ответа" do
    # URL: /api/meetings/preflight?meeting_id=СВ-2026-001&confirmed=5&required=4
    #   &duplicates=0&agenda=true&elapsed_seconds=600&reglament_seconds=1800
    #   &grade_codes=G-16,G-14,G-13&linked_resolutions_effect_rub=250000
    # Ответ: need_meeting, reason_code, reason, cost_rub, burn_rate_per_min_rub,
    #   overtime, zero_meeting_saving_rub, meeting_roi,
    #   linked_resolutions_effect_rub, confirmed, required, duplicates,
    #   agenda_present, reglament_seconds, elapsed_seconds, meeting_id.
    query =
      URI.encode_query(%{
        "meeting_id" => "СВ-2026-001",
        "confirmed" => "5",
        "required" => "4",
        "duplicates" => "0",
        "agenda" => "true",
        "elapsed_seconds" => "600",
        "reglament_seconds" => "1800",
        "grade_codes" => "G-16,G-14,G-13",
        "linked_resolutions_effect_rub" => "250000"
      })

    conn = conn(:get, "/api/meetings/preflight?" <> query) |> Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)

    assert body["meeting_id"] == "СВ-2026-001"
    assert body["need_meeting"] == false
    assert body["reason_code"] == "УСЛОВИЯ_УЖЕ_СХОДЯТСЯ"
    assert body["cost_rub"] == 17_683
    assert body["burn_rate_per_min_rub"] == 1_768
    assert body["overtime"] == false
    assert body["zero_meeting_saving_rub"] == 53_050
    assert body["meeting_roi"] == 14.14
    assert body["confirmed"] == 5
    assert body["required"] == 4
    assert body["duplicates"] == 0
    assert body["agenda_present"] == true
    assert body["reglament_seconds"] == 1800
    assert body["elapsed_seconds"] == 600
    refute Map.has_key?(body, "names")
    refute Map.has_key?(body, "salaries_rub")
  end

  test "GET /api/meetings/preflight возвращает причину при нехватке кворума" do
    conn = conn(:get, "/api/meetings/preflight?confirmed=3&required=4") |> Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["need_meeting"] == true
    assert body["reason_code"] == "КВОРУМ_НЕ_СОБРАН"
  end

  test "GET /api/meetings/preflight возвращает причину при повторных подтверждениях" do
    conn = conn(:get, "/api/meetings/preflight?duplicates=1") |> Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["need_meeting"] == true
    assert body["reason_code"] == "ПОВТОРНЫЕ_ПОДТВЕРЖДЕНИЯ"
  end

  test "GET /api/meetings/preflight возвращает причину без повестки" do
    conn = conn(:get, "/api/meetings/preflight?agenda=false") |> Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["need_meeting"] == true
    assert body["reason_code"] == "ПОВЕСТКА_НЕ_ГОТОВА"
  end

  test "GET /api/meetings/preflight возвращает причину при переработке" do
    conn = conn(:get, "/api/meetings/preflight?elapsed_seconds=1801") |> Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["need_meeting"] == true
    assert body["reason_code"] == "РЕГЛАМЕНТ_ПРЕВЫШЕН"
  end

  test "GET /api/meetings/preflight возвращает причину при низкой отдаче" do
    conn =
      conn(:get, "/api/meetings/preflight?elapsed_seconds=600&linked_resolutions_effect_rub=1") |> Router.call(@opts)

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["need_meeting"] == true
    assert body["reason_code"] == "НИЗКАЯ_ОТДАЧА"
  end

  test "GET /api/meetings/:id/participants.docx отвечает на числовой id и на alias СВ-2026-001" do
    numeric = conn(:get, "/api/meetings/1/participants.docx") |> Router.call(@opts)

    alias_conn =
      conn(:get, "/api/meetings/" <> URI.encode("СВ-2026-001") <> "/participants.docx")
      |> Router.call(@opts)

    assert numeric.status == 200
    assert alias_conn.status == 200
    assert binary_part(numeric.resp_body, 0, 2) == "PK"

    # Сравниваем СОДЕРЖИМОЕ архива, а не сырые байты. :zip.create/3 штампует
    # в локальный заголовок текущее время DOS с шагом 2 секунды, поэтому два
    # содержательно идентичных DOCX, собранных в разные секунды, побайтово
    # различаются (был флак: 396/1 на постороннем для ветки основании).
    # Зафиксировать время нельзя — опция :time возвращает :error.
    entries = fn body ->
      {:ok, files} = :zip.extract(body, [:memory])
      files |> Enum.map(fn {name, content} -> {name, content} end) |> Enum.sort()
    end

    assert entries.(numeric.resp_body) == entries.(alias_conn.resp_body)

    # Состав частей тоже должен совпадать — иначе архивы разные по существу.
    assert length(entries.(numeric.resp_body)) == length(entries.(alias_conn.resp_body))
  end

  test "GET /api/state exposes passive v53 telemetry" do
    conn = conn(:get, "/api/state") |> FrontierDoc.Web.Router.call(@opts)
    assert conn.status == 200
    state = Jason.decode!(conn.resp_body)

    assert is_boolean(state["nlvk_watchdog_ok"])
    assert state["compute_governance_telemetry"]["mode"] == "passive_v53"
    assert is_integer(state["compute_governance_telemetry"]["active_actors"])
    assert is_float(state["compute_governance_telemetry"]["turnstile_p99_ms"])
    assert is_integer(state["compute_governance_telemetry"]["queue_depth_max"])
    assert state["resolution_control_telemetry"]["mode"] == "passive_v53"
    assert is_integer(state["resolution_control_telemetry"]["open_resolutions"])
    assert is_integer(state["resolution_control_telemetry"]["overdue_resolutions"])
    assert is_integer(state["resolution_control_telemetry"]["closed_resolutions"])
  end

  test "GET /api/legal/nlvk/watchdog returns five counters" do
    conn = conn(:get, "/api/legal/nlvk/watchdog") |> FrontierDoc.Web.Router.call(@opts)
    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["status"] in ["ok", "alert"]

    for key <- [
          "zombie_rule",
          "orphan_rule",
          "temporal_collision",
          "supersede_gap",
          "regulatory_lag_alert"
        ] do
      assert Map.has_key?(body["counts"], key)
    end

    assert is_list(body["affected_codes"])
    assert String.ends_with?(body["checked_at_utc"], "Z")
  end

  test "POST /api/legal/nlvk/shadow_rehearsal validates rules and returns metrics" do
    payload = %{
      "candidate_package_id" => "PKG-TEST-B",
      "rules" => [
        %{
          "regulation_code" => "ATK-01-AGGREGATE-VELOCITY-SALAMI",
          "status" => "PENDING_EFFECT",
          "params" => %{"agent_24h_limit_rub" => 250_000}
        }
      ]
    }

    ok_conn =
      conn(:post, "/api/legal/nlvk/shadow_rehearsal", Jason.encode!(payload))
      |> put_req_header("content-type", "application/json")
      |> FrontierDoc.Web.Router.call(@opts)

    assert ok_conn.status == 200
    body = Jason.decode!(ok_conn.resp_body)
    assert body["candidate_package_id"] == "PKG-TEST-B"
    assert body["corpus_size"] == 120
    assert is_float(body["metrics_a"]["fnr"])
    assert is_float(body["metrics_b"]["fpr"])
    assert is_boolean(body["promote_allowed"])
    assert is_list(body["block_reasons"])

    bad_conn =
      conn(:post, "/api/legal/nlvk/shadow_rehearsal", Jason.encode!(%{"rules" => []}))
      |> put_req_header("content-type", "application/json")
      |> FrontierDoc.Web.Router.call(@opts)

    assert bad_conn.status == 400
  end

  test "V54.1-02: серверная проверкаBearer-токена закрывает запись без токена и игнорирует подмену role_id" do
    previous_required = Application.get_env(:frontier_doc, :require_api_auth)
    previous_tokens = Application.get_env(:frontier_doc, :api_tokens)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :require_api_auth, previous_required)
      Application.put_env(:frontier_doc, :api_tokens, previous_tokens)
    end)

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :api_tokens, %{"test-gallia-token" => "gallia"})

    payload = %{
      "role_id" => "caesar",
      "doc_id" => "AUTH-DOC-001",
      "title" => "Директива с проверенной ролью",
      "amount_sesterces" => 100_000,
      "target_units" => ["PROV-GALLIA"]
    }

    body = Jason.encode!(payload)

    denied =
      conn(:post, "/api/dispatch", body)
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert denied.status == 401
    assert Jason.decode!(denied.resp_body)["error"] == "unauthorized"

    bad_token =
      conn(:post, "/api/dispatch", body)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer wrong-token")
      |> Router.call(@opts)

    assert bad_token.status == 401

    allowed =
      conn(:post, "/api/dispatch", body)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer test-gallia-token")
      |> Router.call(@opts)

    assert allowed.status == 200
    role = get_resp_header(allowed, "x-frontier-role")
    assert role == ["gallia"]
  end

  test "V54.3-01 default auth requires token" do
    previous_required = Application.get_env(:frontier_doc, :require_api_auth)
    previous_anonymous = Application.get_env(:frontier_doc, :allow_anonymous_api)
    previous_tokens = Application.get_env(:frontier_doc, :api_tokens)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :require_api_auth, previous_required)
      Application.put_env(:frontier_doc, :allow_anonymous_api, previous_anonymous)
      Application.put_env(:frontier_doc, :api_tokens, previous_tokens)
    end)

    Application.put_env(:frontier_doc, :require_api_auth, nil)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    Application.put_env(:frontier_doc, :api_tokens, %{"default-token" => "gallia"})

    payload =
      Jason.encode!(%{
        "doc_id" => "DEFAULT-AUTH-DOC",
        "title" => "Проверка высокой grade",
        "amount_sesterces" => 120_000,
        "target_units" => ["PROV-GALLIA"]
      })

    denied =
      conn(:post, "/api/dispatch", payload)
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert denied.status == 401

    allowed =
      conn(:post, "/api/dispatch", payload)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer default-token")
      |> Router.call(@opts)

    assert allowed.status == 200
    assert get_resp_header(allowed, "x-frontier-role") == ["gallia"]

    Application.put_env(:frontier_doc, :allow_anonymous_api, true)

    anonymous =
      conn(:post, "/api/dispatch", payload)
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert anonymous.status == 200
  end

  test "V54.3-01 fail-closed without tokens returns 503 auth_not_configured" do
    previous_required = Application.get_env(:frontier_doc, :require_api_auth)
    previous_anonymous = Application.get_env(:frontier_doc, :allow_anonymous_api)
    previous_tokens = Application.get_env(:frontier_doc, :api_tokens)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :require_api_auth, previous_required)
      Application.put_env(:frontier_doc, :allow_anonymous_api, previous_anonymous)
      Application.put_env(:frontier_doc, :api_tokens, previous_tokens)
    end)

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    Application.put_env(:frontier_doc, :api_tokens, %{})

    denied =
      conn(:post, "/api/dispatch", Jason.encode!(%{"doc_id" => "AUTH-DOC-503"}))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert denied.status == 503
    assert Jason.decode!(denied.resp_body)["error"] == "auth_not_configured"
  end

  test "V54.3-01 bad token 401, valid token overrides role_id" do
    previous_required = Application.get_env(:frontier_doc, :require_api_auth)
    previous_anonymous = Application.get_env(:frontier_doc, :allow_anonymous_api)
    previous_tokens = Application.get_env(:frontier_doc, :api_tokens)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :require_api_auth, previous_required)
      Application.put_env(:frontier_doc, :allow_anonymous_api, previous_anonymous)
      Application.put_env(:frontier_doc, :api_tokens, previous_tokens)
    end)

    Application.put_env(:frontier_doc, :require_api_auth, true)
    Application.put_env(:frontier_doc, :allow_anonymous_api, false)
    Application.put_env(:frontier_doc, :api_tokens, %{"tok-gallia" => "gallia"})

    payload =
      Jason.encode!(%{"doc_id" => "AUTH-DOC-ROLE", "role_id" => "caesar", "amount_sesterces" => 1000})

    denied =
      conn(:post, "/api/dispatch", payload)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer wrong-token")
      |> Router.call(@opts)

    assert denied.status == 401

    allowed =
      conn(:post, "/api/dispatch", payload)
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer tok-gallia")
      |> Router.call(@opts)

    assert allowed.status == 200
    assert get_resp_header(allowed, "x-frontier-role") == ["gallia"]
  end

  test "V54.3-01 explicit demo opt-out keeps anonymous writes working" do
    previous_required = Application.get_env(:frontier_doc, :require_api_auth)
    previous_anonymous = Application.get_env(:frontier_doc, :allow_anonymous_api)

    on_exit(fn ->
      Application.put_env(:frontier_doc, :require_api_auth, previous_required)
      Application.put_env(:frontier_doc, :allow_anonymous_api, previous_anonymous)
    end)

    Application.put_env(:frontier_doc, :require_api_auth, nil)
    Application.put_env(:frontier_doc, :allow_anonymous_api, true)

    response =
      conn(:post, "/api/dispatch", Jason.encode!(%{"doc_id" => "AUTH-DOC-DEMO"}))
      |> put_req_header("content-type", "application/json")
      |> Router.call(@opts)

    assert response.status == 200
  end

  test "V59-P0 path traversal in /app/static is rejected" do
    conn = conn(:get, "/app/static/../../mix.exs") |> Router.call(@opts)
    assert conn.status == 403
    refute conn.resp_body =~ "defmodule FrontierDoc.MixProject"
  end

  test "GET /api/audit/export отвечает 200 на полной цепи с ИИ-мандатом (кортеж actor_kind кодируется в JSON)" do
    # До исправления экспорт отвечал 500: SeedDemo кладёт в мандат кортеж
    # {:ai_agent, role, limit}, который Jason не кодирует. /api/state нормализовал
    # его, экспорт — нет (дефект присутствовал в принятом v62.0.0).
    conn(:post, "/api/demo/reset") |> Router.call(@opts)

    conn = conn(:get, "/api/audit/export") |> Router.call(@opts)

    assert conn.status == 200

    bundle = Jason.decode!(conn.resp_body)
    assert is_list(bundle["audit_chain"]) and bundle["audit_chain"] != []
    assert is_integer(bundle["merkle_integrity"]["blocks"])
    assert bundle["documents_count"] == length(bundle["documents"])

    for doc <- bundle["documents"], mandate = doc["mandate"], is_map(mandate) do
      assert is_binary(mandate["actor_kind"]),
             "actor_kind должен быть строкой в JSON, получено: #{inspect(mandate["actor_kind"])}"
    end

    ai_docs =
      Enum.filter(bundle["documents"], &(is_map(&1["mandate"]) and &1["mandate"]["actor_kind"] == "ai_agent"))

    assert ai_docs != [], "в демо-наборе должен быть хотя бы один документ с ИИ-мандатом"
  end

  test "GET /api/audit/export отдаёт полную цепь аудита (seq от 1 до blocks, от genesis к последней), а не хвост из памяти" do
    # Порядок записей в ответе — от genesis к последней (seq 1..blocks), как в
    # роутере до разрезки (list_audit_log хранит newest-first, export делал
    # Enum.reverse). Ветка fda785b на один шаг вернула newest-first, и этот
    # тест зафиксировал его как «как в v62.0.0» — но v62.0.0 на демо-данных
    # отвечал 500 (Tuple в мандате, фикс de8ccf5), так что проверить порядок
    # там было не на чем. Полнота проверяется тем, что самый старый seq равен 1
    # и число записей равно blocks. v63.1.0: oldest-first восстановлен,
    # см. FrontierDoc.AuditChain.Order.
    conn(:post, "/api/demo/reset") |> Router.call(@opts)
    conn = conn(:get, "/api/audit/export") |> Router.call(@opts)
    bundle = Jason.decode!(conn.resp_body)
    seqs = Enum.map(bundle["audit_chain"], & &1["seq"])
    assert seqs == Enum.sort(seqs, :asc)
    assert Enum.min(seqs) == 1
    assert length(seqs) == bundle["merkle_integrity"]["blocks"]
  end

  test "оболочка и Service Worker отдаются с cache-control: no-cache (Aegis #342, обновление без ручной очистки)" do
    for path <- ["/app", "/app/sw.js"] do
      conn = conn(:get, path) |> Router.call(@opts)
      assert conn.status == 200, "#{path} должен отвечать 200"

      assert get_resp_header(conn, "cache-control") == ["no-cache"],
             "#{path}: ожидается cache-control: no-cache, получено #{inspect(get_resp_header(conn, "cache-control"))}"
    end

    conn = conn(:get, "/app/sw.js") |> Router.call(@opts)
    assert get_resp_header(conn, "service-worker-allowed") == ["/app"]
  end

  test "FRONTIERDOC_ALLOWED_HOSTS: чужой Host отклоняется 421 до разбора тела" do
    previous = System.get_env("FRONTIERDOC_ALLOWED_HOSTS")

    on_exit(fn ->
      if is_nil(previous) do
        System.delete_env("FRONTIERDOC_ALLOWED_HOSTS")
      else
        System.put_env("FRONTIERDOC_ALLOWED_HOSTS", previous)
      end
    end)

    System.put_env("FRONTIERDOC_ALLOWED_HOSTS", "GOOD.EXAMPLE.COM:4000, other.example.com")

    conn = conn(:get, "/") |> Router.call(@opts)
    assert conn.status == 421
    assert conn.resp_body == "Misdirected Request"
    assert get_resp_header(conn, "location") == []
  end

  test "FRONTIERDOC_ALLOWED_HOSTS: пустое значение разрешает все Host" do
    previous = System.get_env("FRONTIERDOC_ALLOWED_HOSTS")

    on_exit(fn ->
      if is_nil(previous) do
        System.delete_env("FRONTIERDOC_ALLOWED_HOSTS")
      else
        System.put_env("FRONTIERDOC_ALLOWED_HOSTS", previous)
      end
    end)

    System.put_env("FRONTIERDOC_ALLOWED_HOSTS", "  ")

    conn = conn(:get, "/") |> Router.call(@opts)
    assert conn.status == 302
    assert get_resp_header(conn, "location") == ["/app"]
  end

  test "FRONTIERDOC_ALLOWED_HOSTS: список с портом и регистром пропускает свой Host" do
    previous = System.get_env("FRONTIERDOC_ALLOWED_HOSTS")

    on_exit(fn ->
      if is_nil(previous) do
        System.delete_env("FRONTIERDOC_ALLOWED_HOSTS")
      else
        System.put_env("FRONTIERDOC_ALLOWED_HOSTS", previous)
      end
    end)

    System.put_env("FRONTIERDOC_ALLOWED_HOSTS", "other.example.com, WWW.EXAMPLE.COM:4000")

    conn = conn(:get, "/app") |> Router.call(@opts)
    assert conn.status == 200
  end

  test "Content-Type содержит ровно один charset=utf-8 (без дублирования)" do
    for path <- ["/app", "/api/state"] do
      conn = conn(:get, path) |> Router.call(@opts)
      assert conn.status == 200, "#{path}: статус #{conn.status}"
      [content_type] = get_resp_header(conn, "content-type")

      assert String.split(content_type, "charset=") |> length() == 2,
             "#{path}: ожидается ровно один charset, получено #{inspect(content_type)}"
    end
  end

  test "app.html перезагружается при controllerchange не более одного раза и не теряет открытую форму" do
    core = File.read!(Path.join([Application.app_dir(:frontier_doc, "priv/ui"), "app_core.js"]))
    assert core =~ "addEventListener(\"controllerchange\"", "обработчик переехал в тонкий контроллер"
    assert core =~ "if (!hadController || reloadedOnce) return;", "защита от цикла перезагрузок"
    assert core =~ "if (formOpen) return;", "не перезагружать при открытой форме"
    assert core =~ "reg.update()", "проверка sw.js при загрузке страницы"
  end
end
