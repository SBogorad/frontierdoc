defmodule FrontierDoc.Web.Router do
  @moduledoc """
  Веб-интерфейс и JSON API системы FrontierDoc (Cursus Publicus & Открытая СЭД Enterprise Edition v25) на базе Bandit + Plug.Router.
  Включает классическое 3-панельное рабочее место **Открытая СЭД Корпорация «Синтез» и РМР** (Навигатор папок Открытая СЭД со «Входящими» для всех ролей,
  Мастер создания документов по шаблонам Корпорация, 5-вкладочную Регистрационную Карточку с полноценным Редактором текста документа,
  Листом согласования и Резолюциями/Поручениями), а также инженерные контуры DAG/Меркл, BPMN 2.0, Конвоев М2М/AtomVM и Вытеснения SAP Logon.
  """
  use Plug.Router
  require Logger

  @sse_stats :frontier_doc_sse_stats
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Agents.AgentWorker
  alias FrontierDoc.Meetings.CostMeter
  alias FrontierDoc.DogfoodingHub
  alias FrontierDoc.WebRtcSignaling

  plug Plug.Logger
  # multipart нужен для загрузки вложений; сырое тело читаем отдельным plug.
  plug Plug.Parsers,
    parsers: [:urlencoded, :multipart, :json],
    pass: ["*/*"],
    json_decoder: Jason,
    length: 12_000_000

  plug :read_raw_body

  # CORS: Lustre-клиент (отдельный origin при разработке) обращается к /api/*.
  plug(:cors)
  # V54.3-01: серверная проверка роли включена по умолчанию. Явный демо-opt-out —
  # FRONTIERDOC_ALLOW_ANONYMOUS_API=1 (или Application :allow_anonymous_api).
  # Токены задаются во внешней среде FRONTIERDOC_API_TOKENS=token:role,...
  # — секреты не попадают в репозиторий.
  plug :authenticate_api
  # V54.4: дедупликация повторных мутирующих API-запросов по X-Idempotency-Key.
  plug FrontierDoc.Web.IdempotencyPlug
  plug :match
  plug :dispatch

  # Сохраняем сырое тело для загрузки вложений через curl --data-binary.
  defp read_raw_body(conn, _opts) do
    case conn.path_info do
      ["api", "documents", _doc_id, "attachments"] when conn.method == "POST" ->
        # read_body может вернуть {:more, partial, conn}, если тело больше лимита.
        # Жёсткий match на {:ok, ...} ронял запрос MatchError-ом (HTTP 500).
        case read_body(conn, length: 12_000_000, read_length: 1_000_000) do
          {:ok, body, conn} -> assign(conn, :raw_body, body)
          {:more, _partial, conn} -> assign(conn, :payload_too_large, true)
        end

      _ ->
        conn
    end
  end

  defp cors(conn, _opts) do
    origin = System.get_env("FRONTIERDOC_CORS_ORIGIN") || "*"

    conn
    |> put_resp_header("access-control-allow-origin", origin)
    |> put_resp_header("access-control-allow-methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
    |> put_resp_header("access-control-allow-headers", "content-type, authorization")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("x-frame-options", "DENY")
    |> put_resp_header("referrer-policy", "no-referrer")
    |> put_resp_header("permissions-policy", "geolocation=(), microphone=(), camera=()")
    |> maybe_halt_preflight()
  end

  defp maybe_halt_preflight(%Plug.Conn{method: "OPTIONS"} = conn) do
    conn |> send_resp(204, "") |> halt()
  end

  defp maybe_halt_preflight(conn), do: conn

  defp authenticate_api(
         %Plug.Conn{path_info: ["api" | _]} = conn,
         _opts
       )
       when conn.method != "OPTIONS" do
    cond do
      not auth_required?() ->
        conn

      # Fail-closed: защита включена, но ни одного токена не задано —
      # отклоняем любую запись внятным сообщением вместо обычного 401.
      tokens_empty?(configured_tokens()) ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(
          503,
          Jason.encode!(%{
            error: "auth_not_configured",
            hint:
              "Задайте FRONTIERDOC_API_TOKENS=token:role или включите демо-режим FRONTIERDOC_ALLOW_ANONYMOUS_API=1"
          })
        )
        |> halt()

      true ->
        case bearer_role(conn) do
          {:ok, role_key} ->
            conn =
              if is_map(conn.body_params) and conn.method in ["POST", "PUT", "PATCH", "DELETE"] do
                Map.put(conn, :body_params, Map.put(conn.body_params, "role_id", role_key))
              else
                conn
              end

            conn
            |> put_resp_header("x-frontier-role", role_key)
            |> assign(:authenticated_role, role_key)

          :error ->
            conn
            |> put_resp_content_type("application/json")
            |> send_resp(401, Jason.encode!(%{error: "unauthorized", hint: "Bearer token required"}))
            |> halt()
        end
    end
  end

  defp authenticate_api(conn, _opts), do: conn

  defp auth_required? do
    configured = Application.get_env(:frontier_doc, :require_api_auth)

    cond do
      is_boolean(configured) -> configured
      env_flag?("FRONTIERDOC_REQUIRE_API_AUTH") -> true
      anonymous_api_allowed?() -> false
      true -> true
    end
  end

  defp anonymous_api_allowed? do
    Application.get_env(:frontier_doc, :allow_anonymous_api) == true or
      env_flag?("FRONTIERDOC_ALLOW_ANONYMOUS_API")
  end

  defp env_flag?(name) do
    System.get_env(name) in ["1", "true", "TRUE", "yes"]
  end

  defp bearer_role(conn) do
    with ["Bearer " <> token] <- get_req_header(conn, "authorization"),
         true <- byte_size(token) > 0,
         {:ok, role_key} <- token_role(token) do
      {:ok, role_key}
    else
      _ -> :error
    end
  end

  defp configured_tokens do
    case System.get_env("FRONTIERDOC_API_TOKENS") do
      nil -> Application.get_env(:frontier_doc, :api_tokens, %{})
      raw -> parse_token_pairs(raw)
    end
  end

  defp tokens_empty?(tokens) when is_map(tokens), do: map_size(tokens) == 0
  defp tokens_empty?(_), do: true

  defp token_role(token) do
    case configured_tokens() do
      %{} = map when map_size(map) > 0 -> Map.fetch(map, token)
      _ -> :error
    end
  end

  defp parse_token_pairs(raw) do
    raw
    |> String.split(",", trim: true)
    |> Enum.reduce(%{}, fn pair, acc ->
      case String.split(pair, ":", parts: 2) do
        [token, role] when byte_size(token) > 0 and byte_size(role) > 0 ->
          Map.put(acc, String.trim(token), String.trim(role))

        _ ->
          acc
      end
    end)
  end

  @roles %{
    "caesar" => %{
      id: "caesar",
      mandate_id: "DIPLOMA-CAESAR-001",
      signer_name: "Генерал-прокурор Правительствующего Сената",
      title: "Генерал-прокурор Правительствующего Сената (Санкт-Петербург)",
      role: :consul_imperator,
      home_unit: :rome_h_q,
      unit_code: "ROME-HQ",
      limit_sesterces: 999_999_999,
      is_hq: true
    },
    "agrippa" => %{
      id: "agrippa",
      mandate_id: "DIPLOMA-AGRIPPA-002",
      signer_name: "Президент Адмиралтейств-коллегии",
      title: "Президент Адмиралтейств-коллегии (Генеральный регламент 1720 г.)",
      role: :praefectus_vehiculorum,
      home_unit: :rome_dispatch,
      unit_code: "ROME-DISPATCH",
      limit_sesterces: 1_000_000,
      is_hq: true
    },
    "gallia" => %{
      id: "gallia",
      mandate_id: "DIPLOMA-GALLIA-003",
      signer_name: "Президент Берг-коллегии",
      title: "Президент Берг-коллегии (Табель о рангах 1722 г.)",
      role: :legatus_pro_praetore,
      home_unit: :prov_gallia,
      unit_code: "PROV-GALLIA",
      limit_sesterces: 250_000,
      is_hq: false
    },
    "hispania" => %{
      id: "hispania",
      mandate_id: "DIPLOMA-HISPANIA-004",
      signer_name: "Президент Камер-коллегии",
      title: "Президент Камер-коллегии (казённые сборы и расчёты)",
      role: :legatus_pro_praetore,
      home_unit: :prov_hispania,
      unit_code: "PROV-HISPANIA",
      limit_sesterces: 250_000,
      is_hq: false
    },
    "syria" => %{
      id: "syria",
      mandate_id: "DIPLOMA-SYRIA-005",
      signer_name: "Губернатор Сибирской губернии",
      title: "Губернатор Сибирской губернии (Тобольск и Иркутск)",
      role: :proconsul,
      home_unit: :prov_syria,
      unit_code: "PROV-SYRIA",
      limit_sesterces: 300_000,
      is_hq: false
    },
    "aegyptus" => %{
      id: "aegyptus",
      mandate_id: "DIPLOMA-AEGYPTUS-006",
      signer_name: "Обер-секретарь канцелярии",
      title: "Обер-секретарь канцелярии (Правительствующий Сенат)",
      role: :praefectus_aegypti,
      home_unit: :prov_aegyptus,
      unit_code: "PROV-AEGYPTUS",
      limit_sesterces: 500_000,
      is_hq: false
    }
  }

  get "/" do
    conn
    |> put_resp_content_type("text/html; charset=utf-8")
    |> send_resp(200, render_console_html())
  end

  @version_path Path.join([__DIR__, "..", "..", "..", "VERSION"])
  @external_resource @version_path
  @version @version_path
            |> File.read!()
            |> String.trim()

  get "/healthz" do
    {chain_status, chain_len} = DocumentActor.verify_audit_chain()
    json_resp(conn, 200, %{
      status: "healthy",
      version: @version,
      beam_otp_release: to_string(:erlang.system_info(:otp_release)),
      merkle_chain_status: inspect(chain_status),
      verified_blocks: chain_len
    })
  end

  post "/api/demo/reset" do
    :ok = DocumentActor.reset_state()
    :ok = FrontierDoc.Dispatch.SeedDemo.seed!()
    docs = DocumentActor.list_all_documents()
    json_resp(conn, 200, %{result: "demo_reset_complete", seeded_documents: length(docs)})
  end

  get "/api/audit/export" do
    docs = DocumentActor.list_all_documents()
    audit = DocumentActor.list_audit_log()
    {chain_status, chain_len} = DocumentActor.verify_audit_chain()
    bundle = %{
      exported_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      system: "FrontierDoc v25 Unified Enterprise Открытая СЭД & BPMS",
      merkle_integrity: %{status: inspect(chain_status), blocks: chain_len},
      documents_count: length(docs),
      documents: docs,
      audit_chain: Enum.reverse(audit)
    }
    json_resp(conn, 200, bundle)
  end

  # ─── Совещания (M1–M4) и отпуска (V1–V3): проверки идут через ядро Gleam ───

  # M6 (Слой II): чистое решение «нулевое совещание» без персональных данных.
  # GET /api/meetings/preflight?meeting_id=...&confirmed=5&required=4&duplicates=0
  #   &agenda=true&elapsed_seconds=600&reglament_seconds=1800
  #   &grade_codes=G-16,G-14,G-13&linked_resolutions_effect_rub=250000
  get "/api/meetings/preflight" do
    conn = fetch_query_params(conn)
    params = conn.query_params

    decision =
      CostMeter.preflight(%{
        meeting_id: Map.get(params, "meeting_id", "СВ-2026-001"),
        confirmed: parse_int(Map.get(params, "confirmed", "5"), 5),
        required: parse_int(Map.get(params, "required", "4"), 4),
        duplicates: parse_int(Map.get(params, "duplicates", "0"), 0),
        agenda: Map.get(params, "agenda", "true") == "true",
        elapsed_seconds: parse_int(Map.get(params, "elapsed_seconds", "0"), 0),
        reglament_seconds: parse_int(Map.get(params, "reglament_seconds", "1800"), 1800),
        grade_codes: Map.get(params, "grade_codes", "G-16,G-14,G-13"),
        linked_resolutions_effect_rub: parse_optional_int(Map.get(params, "linked_resolutions_effect_rub"))
      })

    json_resp(conn, 200, decision)
  end

  # M6 «нулевое совещание»: POST-префлайт для кнопки в АРМ. Решение по кворуму
  # и стоимость считаются раздельно; в ответе нет имён, окладов и другой ПДн.
  post "/api/meetings/preflight" do
    case preflight_request(conn.body_params) do
      {:ok, request} ->
        cost =
          CostMeter.preview(
            request.duration_minutes,
            request.participants,
            request.duration_minutes * 60,
            request.effect_rub
          )
        decision = CostMeter.call_decision(request)

        json_resp(conn, 200, %{
          meeting_id: request.meeting_id,
          frontier: 18,
          code: "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM",
          call_needed: decision.call_needed,
          reason_codes: decision.reason_codes,
          cost_rub: cost.cost_rub,
          burn_rate_per_min_rub: cost.burn_rate_per_min_rub,
          reglament_seconds: cost.reglament_seconds,
          elapsed_seconds: cost.elapsed_seconds,
          overtime: cost.overtime,
          linked_resolutions_effect_rub: cost.linked_resolutions_effect_rub,
          meeting_roi: cost.meeting_roi,
          participant_grades: cost.participant_grades,
          duration_minutes: request.duration_minutes,
          confirmed: request.confirmed,
          required: request.required,
          duplicates: request.duplicates,
          agenda: request.agenda
        })

      {:error, reason_codes} ->
        json_resp(conn, 400, %{error: "INVALID_REQUEST", reason_codes: Enum.uniq(reason_codes)})
    end
  end

  get "/api/meetings" do
    conn = fetch_query_params(conn)
    params = conn.query_params

    check =
      FrontierDoc.Pipeline.FrontierGate.verify_easd_meeting_quorum_gate(
        Map.get(params, "meeting_id", "СВ-2026-001"),
        parse_int(Map.get(params, "confirmed", "5"), 5),
        parse_int(Map.get(params, "required", "4"), 4),
        parse_int(Map.get(params, "duplicates", "0"), 0),
        Map.get(params, "agenda", "true") == "true"
      )

    duration_minutes = bounded_int(Map.get(params, "duration_minutes", "30"), 30, 1, 480)
    grade_codes = parse_grades(Map.get(params, "grades", "G-16,G-14,G-13"))
    reglament_seconds =
      parse_int(
        Map.get(params, "reglament_seconds", Integer.to_string(duration_minutes * 60)),
        duration_minutes * 60
      )

    elapsed_seconds =
      parse_int(
        Map.get(params, "elapsed_seconds", Integer.to_string(reglament_seconds)),
        reglament_seconds
      )
    effect = parse_optional_int(Map.get(params, "linked_resolutions_effect_rub"))
    planned = CostMeter.preview(duration_minutes, grade_codes)
    live = CostMeter.preview(duration_minutes, grade_codes, elapsed_seconds, effect)

    json_resp(conn, 200, %{
      meeting_id: Map.get(params, "meeting_id", "СВ-2026-001"),
      frontier: 18,
      code: "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM",
      status: if(check == :ok, do: "ok", else: "quarantine"),
      violations: elem_or_empty(check),
      duration_minutes: duration_minutes,
      reglament_seconds: reglament_seconds,
      elapsed_seconds: live.elapsed_seconds,
      cost_rub: planned.cost_rub,
      burn_rate_per_min_rub: live.burn_rate_per_min_rub,
      current_cost_rub: live.cost_rub,
      overtime: live.overtime,
      linked_resolutions_effect_rub: effect,
      meeting_roi: if(is_nil(effect), do: nil, else: live.meeting_roi),
      participant_grades: planned.participant_grades,
      participants: demo_meeting_participants()
    })
  end

  post "/api/meetings" do
    params = conn.body_params

    check =
      FrontierDoc.Pipeline.FrontierGate.verify_easd_meeting_quorum_gate(
        Map.get(params, "meeting_id", "СВ-2026-001"),
        parse_int(Map.get(params, "confirmed", "5"), 5),
        parse_int(Map.get(params, "required", "4"), 4),
        parse_int(Map.get(params, "duplicates", "0"), 0),
        Map.get(params, "agenda", true) in [true, "true"]
      )

    json_resp(conn, 200, %{
      result: if(check == :ok, do: "ok", else: "quarantine"),
      frontier: 18,
      code: "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM",
      violations: elem_or_empty(check)
    })
  end

  # ─── Задача 52.1.3: вложения документов (upload/download) ───
  #
  # Безопасность: doc_id/att_id валидируются строгой маской (Path Traversal),
  # на диске файл лежит под сгенерированным <uuid>.bin, а не под именем клиента.

  post "/api/documents/:id/attachments" do
    doc_id = conn.path_params["id"]

    cond do
      not safe_id?(doc_id) ->
        json_resp(conn, 400, %{error: "invalid_doc_id"})

      conn.assigns[:payload_too_large] == true ->
        json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: 12_582_912})

      true ->
        case conn.body_params do
          %Plug.Upload{} = upload ->
            attach_upload(conn, doc_id, upload)

          %{"file" => %Plug.Upload{} = upload} ->
            attach_upload(conn, doc_id, upload)

          _ ->
            cond do
              # Сырое тело (curl --data-binary): читаем как поток.
              conn.assigns[:raw_body] != nil and byte_size(conn.assigns[:raw_body]) > 0 ->
                attach_binary(conn, doc_id, conn.assigns[:raw_body],
                  filename: "upload.bin",
                  content_type: "application/octet-stream"
                )

              true ->
                json_resp(conn, 400, %{error: "no_file", hint: "передайте multipart (file) или сырое тело"})
            end
        end
    end
  end

  get "/api/documents/:id/attachments/:att_id" do
    doc_id = conn.path_params["id"]
    att_id = conn.path_params["att_id"]

    cond do
      not safe_id?(doc_id) or not safe_id?(att_id) ->
        json_resp(conn, 400, %{error: "invalid_id"})

      true ->
        path = Path.join([attachments_dir(), doc_id, att_id <> ".bin"])

        case File.read(path) do
          {:ok, data} ->
            meta = read_attachment_meta(doc_id, att_id)
            sha = :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

            # Fail-Closed: если хеш не совпал с записанным — не отдаём файл.
            case meta[:sha256] do
              nil ->
                send_attachment(conn, data, meta)

              expected when expected == sha ->
                send_attachment(conn, data, meta)

              _ ->
                json_resp(conn, 409, %{error: "integrity_violation", att_id: att_id})
            end

          {:error, :enoent} ->
            json_resp(conn, 404, %{error: "attachment_not_found", att_id: att_id})

          {:error, reason} ->
            json_resp(conn, 500, %{error: inspect(reason)})
        end
    end
  end

  get "/api/documents/:id/attachments" do
    doc_id = conn.path_params["id"]

    case safe_id?(doc_id) do
      false ->
        json_resp(conn, 400, %{error: "invalid_doc_id"})

      true ->
        dir = Path.join(attachments_dir(), doc_id)

        files =
          case File.ls(dir) do
            {:ok, names} ->
              names
              |> Enum.filter(&String.ends_with?(&1, ".bin"))
              |> Enum.map(fn name ->
                att_id = String.replace_suffix(name, ".bin", "")
                meta = read_attachment_meta(doc_id, att_id)
                Map.merge(meta, %{att_id: att_id, size: file_size(dir, name)})
              end)

            _ ->
              []
          end

        json_resp(conn, 200, %{doc_id: doc_id, attachments: files})
    end
  end

  # Диагностика живого SSE: сколько кадров отправлено (для автотестов AC-04).
  get "/api/events/stats" do
    frames =
      case :ets.whereis(@sse_stats) do
        :undefined -> 0
        _ ->
          case :ets.lookup(@sse_stats, :frames) do
            [{:frames, n}] -> n
            _ -> 0
          end
      end

    json_resp(conn, 200, %{frames_sent: frames, transport: "sse"})
  end

  # Задача 51.3 (M5): выгрузка списка участников совещания в .docx
  get "/api/meetings/:meeting_id/participants.docx" do
    meeting_id = conn.path_params["meeting_id"]

    # Совещание существует, только если оно есть в реестре демо-совещаний.
    case Enum.find(demo_meetings(), fn m ->
      m.id == meeting_id or meeting_id in Map.get(m, :aliases, [])
    end) do
      nil ->
        json_resp(conn, 404, %{error: "meeting_not_found", meeting_id: meeting_id})

      meeting ->
        case FrontierDoc.Easd.EdmsCoreServices.meeting_participants_docx_binary(
               meeting.id,
               meeting.rk_number,
               meeting.participants
             ) do
          {:ok, binary} ->
            conn
            |> put_resp_content_type(
              "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            )
            |> put_resp_header(
              "content-disposition",
              ~s(attachment; filename="meeting_#{String.replace(to_string(meeting.id), ~r/[^a-zA-Z0-9_-]/, "_")}_participants.docx")
            )
            |> send_resp(200, binary)

          {:error, _reason} ->
            json_resp(conn, 500, %{error: "docx_generation_failed", meeting_id: meeting_id})
        end
    end
  end

  get "/api/vacations" do
    conn = fetch_query_params(conn)
    params = conn.query_params

    check =
      FrontierDoc.Pipeline.FrontierGate.verify_vacation_overlap_gate(
        Map.get(params, "employee_id", "EMP-001"),
        parse_int(Map.get(params, "req_start", "20"), 20),
        parse_int(Map.get(params, "req_end", "30"), 30),
        parse_int(Map.get(params, "existing_start", "1"), 1),
        parse_int(Map.get(params, "existing_end", "10"), 10),
        Map.get(params, "deputy_on_vacation", "false") == "true",
        Map.get(params, "has_deputy", "true") == "true"
      )

    json_resp(conn, 200, %{
      employee_id: Map.get(params, "employee_id", "EMP-001"),
      frontier: 25,
      code: "ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY",
      status: if(check == :ok, do: "ok", else: "quarantine"),
      violations: elem_or_empty(check),
      requests: demo_vacation_requests()
    })
  end

  post "/api/vacations" do
    params = conn.body_params

    # Контракт формы Lustre: start_day / end_day / deputy.
    # Существующий отпуск (для проверки пересечения) берём из демо-реестра.
    existing = demo_existing_vacation()

    check =
      FrontierDoc.Pipeline.FrontierGate.verify_vacation_overlap_gate(
        Map.get(params, "employee", Map.get(params, "employee_id", "EMP-001")),
        parse_int(Map.get(params, "start_day", Map.get(params, "req_start", "20")), 20),
        parse_int(Map.get(params, "end_day", Map.get(params, "req_end", "30")), 30),
        existing.start_day,
        existing.end_day,
        Map.get(params, "deputy_on_vacation", false) in [true, "true"],
        has_deputy?(Map.get(params, "deputy", "Соколов Д. М."))
      )

    codes = elem_or_empty(check)

    json_resp(conn, 200, %{
      result: if(check == :ok, do: "ok", else: "quarantine"),
      allowed: check == :ok,
      reason_codes: codes,
      frontier: 25,
      code: "ADMIN-VACATION-NO-OVERLAP-DEPUTY-READY",
      violations: codes
    })
  end

  # ─── Lustre-клиент (v49): сборка ui/ отдаётся как SPA ───
  get "/app" do
    conn
    |> put_resp_content_type("text/html")
    |> send_file(200, ui_dist_path("app.html"))
  end

  # PWA Service Worker (v52.4.0): строгий Content-Type и scope-заголовок.
  get "/app/sw.js" do
    conn
    |> put_resp_header("service-worker-allowed", "/app")
    |> put_resp_content_type("text/javascript")
    |> send_file(200, ui_dist_path("sw.js"))
  end

  get "/app/static/*path" do
    # path_info для /app/static/a/b.mjs = ["app", "static", "a", "b.mjs"]
    segments = Enum.drop(conn.path_info, 2)

    case safe_ui_static_path(segments) do
      {:ok, path} ->
        if File.regular?(path) do
          conn
          |> put_resp_content_type(mime_for(path))
          |> send_file(200, path)
        else
          conn
          |> put_resp_content_type("text/plain; charset=utf-8")
          |> send_resp(404, "Not Found")
        end

      :error ->
        conn
        |> put_resp_content_type("text/plain; charset=utf-8")
        |> send_resp(403, "Forbidden static path")
    end
  end

  forward "/api/v1/potential", to: FrontierDoc.Web.PotentialGuardRouter
  forward "/api/v1/pre_meeting", to: FrontierDoc.Web.PreMeetingRouter

  get "/api/state" do
    {total_documents, docs} =
      case Map.get(conn.query_params, "limit") do
        "all" ->
          all_docs = DocumentActor.list_all_documents()
          {length(all_docs), all_docs}

        raw when is_binary(raw) ->
          case Integer.parse(raw) do
            {n, ""} when n > 0 -> DocumentActor.list_recent_documents(DocumentActor, min(n, 500))
            _ -> DocumentActor.list_recent_documents(DocumentActor, 50)
          end

        _ ->
          DocumentActor.list_recent_documents(DocumentActor, 50)
      end
    {chain_status, chain_len} = DocumentActor.verify_audit_chain()

    # actor_kind у ИИ-агентов — кортеж ({:ai_agent, role, limit}); Jason его не кодирует,
    # поэтому наружу отдаём нормализованную строковую форму, а роль — отдельным полем.
    roles =
      Map.new(@roles, fn {key, role} ->
        {key, Map.put(role, :actor_kind, normalize_actor_kind(Map.get(role, :actor_kind, :human)))}
      end)

    # Периферийный бейдж: какой контур хранилища активен (ETS локально / PostgreSQL в compose).
    storage_adapter =
      case FrontierDoc.Storage.Adapter.impl() do
        FrontierDoc.Storage.Adapter.PostgresAdapter -> "PostgreSQL 16"
        _ -> "ETS"
      end

    documents =
      Enum.map(docs, fn doc ->
        case Map.get(doc, :mandate) do
          %{actor_kind: kind} = mandate ->
            Map.put(doc, :mandate, Map.put(mandate, :actor_kind, normalize_actor_kind(kind)))

          _ ->
            doc
        end
      end)

    # История действий (Audit Timeline): плоский список для клиента.
    # Никаких ПДн — только роли, события и короткие хеши (ATK-08).
    audit_events =
      DocumentActor.list_recent_audit_log()
      |> Enum.reverse()
      |> Enum.map(fn entry ->
        %{
          seq: Map.get(entry, :seq, 0),
          event: to_string(Map.get(entry, :event, "")),
          doc_id: to_string(Map.get(entry, :doc_id, "")),
          actor: to_string(Map.get(entry, :actor, "")),
          ts_ms: Map.get(entry, :timestamp_ms, 0),
          hash_short:
            entry
            |> Map.get(:entry_hash, "")
            |> to_string()
            |> String.slice(0, 12)
        }
      end)

    # v53.0.0 / T-01: пассивные телеметрические хуки. Никаких новых кнопок и ПДн —
    # только обезличенные агрегаты BEAM и счётчики резолюций из реестра актора.
    compute = beam_compute_telemetry(audit_events)
    resolutions = resolution_telemetry(documents)
    nlvk_ok = FrontierDoc.Legal.NlvkValidityWatchdog.registry_ok?()

    json_resp(conn, 200, %{
      roles: roles,
      storage_adapter: storage_adapter,
      audit_events: audit_events,
      total_documents: total_documents,
      documents: documents,
      audit_chain: %{status: inspect(chain_status), verified_entries: chain_len},
      nlvk_watchdog_ok: nlvk_ok,
      compute_governance_telemetry: compute,
      resolution_control_telemetry: resolutions
    })
  end

  # ─── v53.0.0, Контур B: сторож валидности NLVK (read-only) ───
  get "/api/legal/nlvk/watchdog" do
    result = FrontierDoc.Legal.NlvkValidityWatchdog.check()

    json_resp(conn, 200, %{
      status: to_string(result.status),
      counts: %{
        zombie_rule: Map.fetch!(result.counts, :zombie_rule),
        orphan_rule: Map.fetch!(result.counts, :orphan_rule),
        temporal_collision: Map.fetch!(result.counts, :temporal_collision),
        supersede_gap: Map.fetch!(result.counts, :supersede_gap),
        regulatory_lag_alert: Map.fetch!(result.counts, :regulatory_lag_alert)
      },
      affected_codes: result.affected_codes,
      checked_at_utc: result.checked_at_utc
    })
  end

  # ─── v53.0.0, Контур B: теневая репетиция Diff(A, B) без мутации боевого состояния ───
  post "/api/legal/nlvk/shadow_rehearsal" do
    params = conn.body_params
    package_id = Map.get(params, "candidate_package_id")
    rules = Map.get(params, "rules")

    case {package_id, rules} do
      {package_id, rules} when is_binary(package_id) and byte_size(package_id) > 0 and is_list(rules) ->
        case FrontierDoc.Legal.ShadowRehearsalEngine.run(package_id, rules) do
          {:ok, result} -> json_resp(conn, 200, result)

          {:error, :invalid_rules} ->
            json_resp(conn, 400, %{
              error: "INVALID_RULES",
              detail: "rules must be a non-empty array of normative candidates"
            })
        end

      _ ->
        json_resp(conn, 400, %{
          error: "INVALID_REQUEST",
          detail: "candidate_package_id (string) and non-empty rules[] are required"
        })
    end
  end

  get "/api/ocel2" do
    docs = DocumentActor.list_all_documents()
    audit = DocumentActor.list_audit_log()
    ocel = FrontierDoc.Telemetry.OcelExporter.export_ocel2_json(docs, audit)
    json_resp(conn, 200, ocel)
  end

  get "/api/simulate" do
    docs = DocumentActor.list_all_documents()
    sim = FrontierDoc.Telemetry.SimulationEngine.simulate_network_state(docs)
    json_resp(conn, 200, sim)
  end

  get "/api/federation/sync" do
    docs = DocumentActor.list_all_documents()
    audit = DocumentActor.list_audit_log()
    manifest = FrontierDoc.Storage.StorageEngine.build_federation_sync_manifest(docs, audit)
    json_resp(conn, 200, manifest)
  end

  get "/api/easd/workflow" do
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

  get "/api/easd/distribution_gate" do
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

  get "/api/easd/smart_normative" do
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

  get "/api/workload/goal_seek" do
    conn = fetch_query_params(conn)
    params = %{
      employee_id: Map.get(conn.query_params, "employee_id", "ПТО-ИНЖ"),
      initial_required_minutes: parse_int(Map.get(conn.query_params, "init_min"), 960),
      ai_offloaded_minutes: parse_int(Map.get(conn.query_params, "ai_min"), 480),
      peer_shifted_minutes: parse_int(Map.get(conn.query_params, "peer_min"), 160),
      calm_ceiling_minutes: parse_int(Map.get(conn.query_params, "calm_max"), 384),
      batch_id: Map.get(conn.query_params, "batch_id", "AI-BATCH-ОЦ2-140"),
      delegated_microtasks_count: parse_int(Map.get(conn.query_params, "microtasks"), 118),
      directive_acts_in_batch: parse_int(Map.get(conn.query_params, "directives"), 0),
      max_task_amount_rub: parse_int(Map.get(conn.query_params, "max_rub"), 120_000),
      mchd_auto_limit_rub: parse_int(Map.get(conn.query_params, "mchd_limit"), 150_000),
      department_id: Map.get(conn.query_params, "dept_id", "ОЦ-2-ПТО"),
      initial_total_tasks: parse_int(Map.get(conn.query_params, "init_tasks"), 140),
      retained_human_tasks: parse_int(Map.get(conn.query_params, "ret_tasks"), 12),
      shifted_to_peers_tasks: parse_int(Map.get(conn.query_params, "shift_tasks"), 10),
      delegated_to_ai_tasks: parse_int(Map.get(conn.query_params, "ai_tasks"), 118)
    }

    res = FrontierDoc.Workload.GoalSeekRebalancerEngine.evaluate_goal_seek_rebalance(params)
    json_resp(conn, 200, res)
  end

  get "/api/events/stream" do
    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("connection", "keep-alive")
      |> put_resp_header("access-control-allow-origin", "*")
      |> send_chunked(200)

    # frames=N — поток из N кадров (самозавершается; так работают curl и тесты).
    # frames=0 — режим браузера: поток держится, EventSource переподключается сам.
    frames = parse_int(conn.query_params["frames"], 3)

    case frames do
      0 -> stream_sse_forever(conn, 1)
      n -> stream_sse(conn, n, 1)
    end
  end

  get "/api/edo/medo_etran_clearing" do
    conn = fetch_query_params(conn)
    params = %{
      upd_doc_id: Map.get(conn.query_params, "upd_id", "УПД-ФНС970-2026-503"),
      upd_format_version_x100: parse_int(Map.get(conn.query_params, "upd_fmt"), 503),
      mchd_cprr_active: Map.get(conn.query_params, "mchd_active", "true") != "false",
      upd_amount_rub: parse_int(Map.get(conn.query_params, "upd_rub"), 240_000),
      mchd_max_limit_rub: parse_int(Map.get(conn.query_params, "mchd_limit"), 300_000),
      etran_doc_id: Map.get(conn.query_params, "etran_id", "B2B-Клиринг-ГУ29-ФДУ92-774"),
      ukep_verified: Map.get(conn.query_params, "ukep_ok", "true") != "false",
      els_subaccount_balance_rub: parse_int(Map.get(conn.query_params, "els_rub"), 850_000),
      etran_tariff_charge_rub: parse_int(Map.get(conn.query_params, "charge_rub"), 195_000),
      medo_packet_id: Map.get(conn.query_params, "medo_id", "МЭДО-МИНТРАНС-2026-119"),
      medo_passport_valid: Map.get(conn.query_params, "medo_valid", "true") != "false",
      foiv_ukep_attached: Map.get(conn.query_params, "foiv_ukep", "true") != "false",
      elapsed_days: parse_int(Map.get(conn.query_params, "elapsed_days"), 5),
      statutory_deadline_days: parse_int(Map.get(conn.query_params, "deadline_days"), 15)
    }

    res = FrontierDoc.EDO.MedoEtranMchdClearingEngine.evaluate_external_edo_clearing(params)
    json_resp(conn, 200, res)
  end

  get "/api/easd/archival_epk" do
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

  get "/api/workload/feasibility" do
    conn = fetch_query_params(conn)
    params = %{
      employee_id: Map.get(conn.query_params, "employee_id", "ИСП-ОЦ2-ИНЖЕНЕР-01"),
      active_tasks_count: parse_int(Map.get(conn.query_params, "active_tasks"), 6),
      total_required_minutes: parse_int(Map.get(conn.query_params, "total_req_min"), 310),
      available_window_minutes: parse_int(Map.get(conn.query_params, "avail_min"), 480),
      closed_tasks_in_shift: parse_int(Map.get(conn.query_params, "closed_tasks"), 14),
      min_cognitive_minutes_per_task: parse_int(Map.get(conn.query_params, "min_cog_min"), 15),
      shift_window_minutes: parse_int(Map.get(conn.query_params, "shift_min"), 480),
      concurrent_wip_tasks: parse_int(Map.get(conn.query_params, "wip_tasks"), 6),
      max_safe_wip_limit: parse_int(Map.get(conn.query_params, "max_wip"), 10),
      context_switch_loss_pct: parse_int(Map.get(conn.query_params, "ctx_loss_pct"), 18)
    }

    res = FrontierDoc.Workload.HumanWorkloadFeasibilityEngine.evaluate_employee_workload(params)
    json_resp(conn, 200, res)
  end

  get "/api/easd/crew_briefing" do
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

  get "/api/enterprise/sap_sandbox" do
    conn = fetch_query_params(conn)
    params = %{
      transaction_code: Map.get(conn.query_params, "tx_code", "MIRO->UPD-RECONCILE"),
      shell_ttfb_ms: parse_int(Map.get(conn.query_params, "ttfb_ms"), 18),
      max_shell_ttfb_ms: parse_int(Map.get(conn.query_params, "max_ttfb_ms"), 50),
      rfc_bapi_wrapped_in_typespec: Map.get(conn.query_params, "typespec_wrapped", "true") != "false",
      doc_id: Map.get(conn.query_params, "doc_id", "УПД-СМЕЖ-2026-802"),
      gost_streebog_bits: parse_int(Map.get(conn.query_params, "streebog_bits"), 256),
      mchd_format_version: parse_int(Map.get(conn.query_params, "mchd_version"), 3),
      cprr_status_active: Map.get(conn.query_params, "cprr_active", "true") != "false",
      rust_nif_panic_guarded: Map.get(conn.query_params, "panic_guarded", "true") != "false",
      sandbox_tier: parse_int(Map.get(conn.query_params, "sandbox_tier"), 3),
      cold_start_ms: parse_int(Map.get(conn.query_params, "cold_start_ms"), 115),
      max_tier_cold_start_ms: parse_int(Map.get(conn.query_params, "max_cold_start_ms"), 150),
      host_kernel_shared_docker: Map.get(conn.query_params, "shared_docker", "false") == "true",
      network_egress_denied: Map.get(conn.query_params, "egress_denied", "true") != "false"
    }

    res = FrontierDoc.Enterprise.SapMigrationSandboxEngine.evaluate_sap_and_sandbox_gate(params)
    json_resp(conn, 200, res)
  end

  get "/api/iot/atomvm" do
    conn = fetch_query_params(conn)
    params = %{
      boundary_id: Map.get(conn.query_params, "boundary_id", "FFI-GATE-WAGON-94810234"),
      schema_version: parse_int(Map.get(conn.query_params, "schema_version"), 25),
      payload_bytes: parse_int(Map.get(conn.query_params, "payload_bytes"), 512),
      max_frame_bytes: parse_int(Map.get(conn.query_params, "max_frame_bytes"), 4096),
      verified_decoder_tag: Map.get(conn.query_params, "verified_decoder_tag", "true") != "false",
      wagon_mcu_id: Map.get(conn.query_params, "wagon_mcu_id", "ESP32-ATOMVM-WAGON-94810234"),
      frame_magic_byte: parse_int(Map.get(conn.query_params, "frame_magic_byte"), 253),
      heap_used_bytes: parse_int(Map.get(conn.query_params, "heap_used_bytes"), 28672),
      max_atomvm_heap_bytes: parse_int(Map.get(conn.query_params, "max_atomvm_heap_bytes"), 65536),
      crc_valid: Map.get(conn.query_params, "crc_valid", "true") != "false",
      module_name: Map.get(conn.query_params, "module_name", "frontier_rules/frontiers/convoy_platooning_frontier"),
      erlang_exports_count: parse_int(Map.get(conn.query_params, "erlang_exports"), 3),
      js_exports_count: parse_int(Map.get(conn.query_params, "js_exports"), 3),
      atomvm_exports_count: parse_int(Map.get(conn.query_params, "atomvm_exports"), 3),
      divergent_target_signatures: parse_int(Map.get(conn.query_params, "divergent_sigs"), 0)
    }

    res = FrontierDoc.IoT.AtomVMEdgeGateway.evaluate_atomvm_edge_frame(params)
    json_resp(conn, 200, res)
  end

  get "/api/otp/supervision" do
    conn = fetch_query_params(conn)
    params = %{
      actor_id: Map.get(conn.query_params, "actor_id", "ACTOR-CONVOY-709"),
      mailbox_depth: parse_int(Map.get(conn.query_params, "mailbox_depth"), 42),
      max_mailbox_watermark: parse_int(Map.get(conn.query_params, "max_watermark"), 500),
      restarts_in_window: parse_int(Map.get(conn.query_params, "restarts"), 1),
      max_restarts: parse_int(Map.get(conn.query_params, "max_restarts"), 5),
      window_seconds: parse_int(Map.get(conn.query_params, "window_sec"), 60),
      from_vsn: parse_int(Map.get(conn.query_params, "from_vsn"), 24),
      to_vsn: parse_int(Map.get(conn.query_params, "to_vsn"), 25),
      state_schema_compatible: Map.get(conn.query_params, "compatible", "true") != "false"
    }

    res = FrontierDoc.OTP.SupervisionHotSwapEngine.evaluate_otp_resilience(params)
    json_resp(conn, 200, res)
  end

  get "/api/convoy/evaluate" do
    conn = fetch_query_params(conn)
    params = %{
      convoy_speed_kmh: parse_int(Map.get(conn.query_params, "convoy_speed"), 75),
      joining_speed_kmh: parse_int(Map.get(conn.query_params, "join_speed"), 74),
      gap_meters: parse_int(conn.query_params["gap_m"], 6),
      min_safe_gap_meters: parse_int(conn.query_params["min_gap_m"], 4),
      time_to_clear_switch_sec: parse_int(conn.query_params["clear_sec"], 12),
      safety_margin_sec: parse_int(conn.query_params["margin_sec"], 8),
      following_convoy_headway_sec: parse_int(conn.query_params["headway_sec"], 30),
      energy_saved_kwh: parse_int(conn.query_params["saved_kwh"], 420),
      slipstream_bonus_pct: parse_int(conn.query_params["bonus_pct"], 35)
    }

    res = FrontierDoc.Convoy.ConvoyPlatooningEngine.evaluate_convoy_maneuver(params)
    json_resp(conn, 200, res)
  end

  get "/api/bpms/evaluate" do
    conn = fetch_query_params(conn)
    c = parse_int(Map.get(conn.query_params, "c"), 420_000) * 1.0
    t = parse_int(Map.get(conn.query_params, "t"), 7)
    reserve = parse_int(Map.get(conn.query_params, "reserve"), 500_000) * 1.0
    branches = parse_int(Map.get(conn.query_params, "branches"), 2)
    timeouts = parse_int(Map.get(conn.query_params, "timeouts"), 0)

    res =
      FrontierDoc.BPMS.BpmnActorEngine.compute_annuity_and_transferred_effect(
        c,
        0.12,
        t,
        reserve,
        "GW-CURSUS-MAIN",
        branches,
        timeouts
      )

    json_resp(conn, 200, res)
  end

  get "/api/cqrs/stream" do
    conn = fetch_query_params(conn)
    audit = DocumentActor.list_audit_log()

    max_seq =
      case Map.get(conn.query_params, "up_to_seq") do
        nil -> :infinity
        "" -> :infinity
        val -> parse_int(val, :infinity)
      end

    projection = FrontierDoc.CQRS.DocumentAggregate.replay_audit_stream(audit, max_seq)
    json_resp(conn, 200, projection)
  end

  get "/llms.txt" do
    llms_doc = """
    # FrontierDoc: Cursus Publicus & Открытая СЭД Enterprise Edition (v51.1.0)
    > Корпоративная СЭД, Открытая СЭД Корпорация «Синтез», межведомственный контур МЭДО/ФНС/B2B-Клиринг, Архив ЭПК и BPMS нового поколения на стеке Elixir (OTP 27) + Gleam 1.19.2 (Regulation-as-Code).
    > Архитектура защищена 32 детерминированными фронтирами Gleam (109 нормативных шифров), 33 теоремами Lean 4 и 93 мутационными тестами.

    ## Контракты API для ИИ-агентов и внешней интеграции (31 маршрут)
    - `GET  /healthz`                    : Проверка готовности узла BEAM OTP 27 и целостности цепи Меркла.
    - `POST /api/demo/reset`             : Мгновенный сброс демонстрационного стенда к эталонному набору документов.
    - `GET  /api/audit/export`           : Выгрузка криптографического пакета доказательств и всей цепи Меркла.
    - `GET  /api/state`                  : Неблокирующее чтение реестра документов из `:ets`, проверка цепочки Меркла и пассивные телеметрические хуки v53.
    - `GET  /api/legal/nlvk/watchdog`    : Контур B — сторож валидности NLVK (5 классов аномалий, UTC, read-only).
    - `POST /api/legal/nlvk/shadow_rehearsal` : Контур B — теневая репетиция Diff(A, B) на 120 документах Golden Corpus без мутации боевого состояния.
    - `POST /api/agent/draft`            : Поручение цифровому референту с циклом самоисправления через `FrontierGate.precheck_draft/2`.
    - `POST /api/dispatch`               : Подписание документа (`Ed25519` + `VerifiedPermit`) и веерная рассылка по подразделениям.
    - `POST /api/acknowledge`            : Квитирование или заявление коллизии подразделением с пересчётом кворума.
    - `POST /api/legal_hold`             : Наложение/снятие юридического удержания (`MOREQ-LEGAL-HOLD-FREEZE`).
    - `POST /api/revoke`                 : Отзыв акта с каскадной приостановкой дочерних документов в графе DAG (`CUI -> CIM -> IRS`).
    - `GET  /api/simulate`               : DES-прогноз выполнения 24-часового SLA квитирования и остатка бюджетов DAG.
    - `GET  /api/federation/sync`        : Федеративная сверка корней Меркла и клиринговых балансов 6 узлов (`:pg`).
    - `GET  /api/cqrs/stream`            : Event Sourcing реконструкция агрегатов на любой момент времени (`?up_to_seq=N`).
    - `GET  /api/ocel2`                  : Экспорт объектно-центричного графа событий `OCEL 2.0`.
    - `GET  /api/bpms/evaluate`          : Фронтир #13 — детерминизм шлюзов BPMN 2.0, аннуитет и защита перенесённого эффекта.
    - `GET  /api/convoy/evaluate`        : Фронтир #14 — кинематика виртуальной сцепки вагонов (Tail-Join, Peel-Off) и М2М-клиринг.
    - `GET  /api/otp/supervision`        : Фронтир #15 — контроль очереди акторов BEAM, супервизоров и Hot Code Swap `code_change/3`.
    - `GET  /api/iot/atomvm`             : Фронтир #16 — защита FFI-границы, кадры микроконтроллеров AtomVM/ESP32 (64 КБ) и паритет таргетов.
    - `GET  /api/enterprise/sap_sandbox` : Фронтир #17 — вытеснение SAP Logon (`Deferred Props <= 50 мс`), ГОСТ/МЧД 003 через Gleamler NIF и 3-уровневая песочница ИИ.
    - `GET  /api/easd/workflow`          : Фронтир #18 — делопроизводство Открытая СЭД Корпорация «Синтез» (РК и Редактор документа, Лист согласования, Резолюции и Поручения в РМР).
    - `GET  /api/easd/distribution_gate` : Фронтир #19 — сверка подписанного и визового экземпляров (пп. 2.61–2.63 Типового регламента СЭД), полнота Указателя рассылки и защита RBAC-152ФЗ.
    - `GET  /api/easd/crew_briefing`     : Фронтир #20 — шлюз Открытая СЭД -> АСОУ / АРМ Персонала / АС-Телеметрия (блокировка явки бригад без инструктажа по п. 6.10 Стандарту допуска ISO 45001 и квитирование ТРА станций).
    - `GET  /api/easd/smart_normative`   : Фронтир #21 — SMART-распоряжения (каскадная отмена заменяемых актов и сверка параметров текста и JSON АСОУ/ЦЭД).
    - `GET  /api/workload/feasibility`   : Фронтир #22 — математический контроль задач «В работе» (WIP ≤ 12, ρ ≤ 100%) и детектор аномалии «100 задач одним человеком».
    - `GET  /api/workload/goal_seek`     : Фронтир #23 — обратный решатель Goal-Seek в коридор «Спокойной кабины» [55%, 80%] (264..384 мин) и закон сохранения поручений Парето.
    - `GET  /api/edo/medo_etran_clearing`: Фронтир #24 — внешний ЮЗЭДО ФНС (УПД 5.03 по Приказу № ЕД-7-26/970@ + МЧД 003 ЦПРР), шлюз АС B2B-Клиринг (резерв ЕЛС субсчёт № 4.1) и МЭДО ФОИВ.
    - `GET  /api/admin/governance`       : Фронтир #25 — состояние Админ-панели СЭД, живых Feature Flags в `:ets`, матрицы замещения И.О., Номенклатуры дел и маршрутов.
    - `POST /api/admin/feature_flags`    : Фронтир #25 — детерминированная проверка и сохранение переключения Feature Flags в `:ets` и `:disk_log`.
    - `GET  /api/easd/archival_epk`       : Фронтир #26 — архивное делопроизводство, экспертиза ценности ЭПК, описи дел и акты о выделении к уничтожению (Раздел 6 Типового регламента СЭД).
    - `GET & POST /api/easd/ux_redline_hierarchy` : Фронтир #27 — Redline-Diff SMART, дерево резолюций «Матрёшка», конструктор маршрута с проверкой SoD.
    - `GET & POST /api/easd/core_services` : Слой II — прикладные сервисы Открытой СЭД и бенчмарк Golden Corpus Shadow Mode.
    - `GET & POST /api/easd/structured_authoring` : Фронтир #28 — структурированное авторство без ручного форматирования (Zero-Formatting AST, автошаблоны и SHA-256 справочники ИИ).
    - `GET & POST /api/simulation/monte_carlo_twin` : Фронтир #29 (Архитектор «Лаплас») — синхронная модель процесса ДО/ПОСЛЕ, ИИ-опросник, радиус поражения смежных процессов и симулятор Монте-Карло (10 000 прогонов на 1M+ людей и 12,5M+ ИИ-агентов до подписания).
    - `GET & POST /api/simulation/counterfactual_patch` : Фронтир #30 (Куратор-Верификатор «Эгида» & «Лаплас») — обратный стохастический синтезатор контрпредложений (P99 <= SLA, R_0 <= 0.85, минимальный AST-diff) и 30-суточный Time-Travel симулятор каскадных волн нагрузки.
    - `GET & POST /api/security/ten_attack_vectors
    - GET /api/storage/longevity_20yr` : Фронтиры #31 и #32 (Релиз v51.1.0) — 10 приоритетных фронтиров защиты от реальных векторов атак (ATK-01..ATK-10: агрегатные лимиты против салями, BEC смена реквизитов, Taint-tracking, первичный реестр, разделение агентов, Kill-Switch, темпоральная валидность, контур 152-ФЗ без ПДн в Меркле, защита от ритуальной подписи, Fail-Closed и Nonce Anti-Replay) и честная смета пилота на 50 000 агентов.
    - `GET  /api/events/stream`          : Поток Server-Sent Events (SSE с CORS) для синхронизации двух приложений (`Сервер :4000 <-> Клиент АРМ :4001`).
    - `GET  /openapi.json`               : Строгая схема OpenAPI 3.1 для property-based фаззинга через `Schemathesis`.
    """

    conn
    |> put_resp_content_type("text/plain; charset=utf-8")
    |> send_resp(200, llms_doc)
  end

  get "/openapi.json" do
    schema = %{
      openapi: "3.1.0",
      info: %{
        title: "FrontierDoc Enterprise Открытая СЭД, МЭДО/ФНС/B2B-Клиринг, Архив ЭПК, ECM & BPMS API",
        version: @version,
        description: "TypeSpec-derived strict contract for Schemathesis property-based fuzzing across 32 Gleam frontiers (109 normative codes)"
      },
      paths: %{
        "/healthz" => %{"get" => %{"summary" => "OTP 27 & Merkle chain healthcheck", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/demo/reset" => %{"post" => %{"summary" => "Reset demo state to 6 seed documents", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/audit/export" => %{"get" => %{"summary" => "Export signed Merkle audit bundle", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/state" => %{"get" => %{"summary" => "Get ETS state, Merkle chain status and passive v53 telemetry", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/meetings/preflight" => %{
          "get" => %{"summary" => "М6: спокойное решение о нулевом совещании по кворуму, повторным подтверждениям, повестке, переработке и отдаче (параметры: meeting_id, confirmed, required, duplicates, agenda, elapsed_seconds, reglament_seconds, grade_codes, linked_resolutions_effect_rub)", "responses" => %{"200" => %{"description" => "OK"}}},
          "post" => %{"summary" => "M6 preflight: JSON body meeting_id, duration_minutes (1..480), confirmed, required, duplicates, agenda, participants[{grade_code,status}], optional linked_resolutions_effect_rub; returns call_needed, reason_codes and anonymous cost fields", "responses" => %{"200" => %{"description" => "OK"}, "400" => %{"description" => "Invalid request"}}}
        },
        "/api/legal/nlvk/watchdog" => %{"get" => %{"summary" => "NLVK validity watchdog: 5 anomaly classes, UTC, read-only", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/legal/nlvk/shadow_rehearsal" => %{"post" => %{"summary" => "Shadow rehearsal Diff(A, B) on 120-document Golden Corpus (fail-closed promotion gate)", "responses" => %{"200" => %{"description" => "OK"}, "400" => %{"description" => "Invalid rules"}}}},
        "/api/agent/draft" => %{"post" => %{"summary" => "Draft with Gleam self-repair loop", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/dispatch" => %{"post" => %{"summary" => "Verify across Gleam frontiers, sign with Ed25519, and broadcast", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/acknowledge" => %{"post" => %{"summary" => "Acknowledge or dispute document in province", "responses" => %{"200" => %{"description" => "OK"}, "404" => %{"description" => "Not Found"}}}},
        "/api/legal_hold" => %{"post" => %{"summary" => "Toggle MoReq2010 M09 Legal Hold freeze", "responses" => %{"200" => %{"description" => "OK"}, "404" => %{"description" => "Not Found"}}}},
        "/api/revoke" => %{"post" => %{"summary" => "Revoke parent document and cascade suspend DAG descendants", "responses" => %{"200" => %{"description" => "OK"}, "423" => %{"description" => "Locked by Legal Hold"}, "404" => %{"description" => "Not Found"}}}},
        "/api/simulate" => %{"get" => %{"summary" => "Run DES simulation for 24h SLA and DAG budgets", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/federation/sync" => %{"get" => %{"summary" => "Verify federated Merkle roots across 6 nodes", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/cqrs/stream" => %{"get" => %{"summary" => "Replay CQRS event stream up to sequence N", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/ocel2" => %{"get" => %{"summary" => "Export OCEL 2.0 event graph", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/bpms/evaluate" => %{"get" => %{"summary" => "Frontier 13: BPMN 2.0 gateway determinism and annuity shield", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/convoy/evaluate" => %{"get" => %{"summary" => "Frontier 14: Autonomous wagon convoy kinematics and M2M clearing", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/otp/supervision" => %{"get" => %{"summary" => "Frontier 15: BEAM mailbox backpressure, supervisor restarts, and hot code swap", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/iot/atomvm" => %{"get" => %{"summary" => "Frontier 16: FFI boundary guard, AtomVM ESP32 64KB telemetry, and multi-target parity", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/enterprise/sap_sandbox" => %{"get" => %{"summary" => "Frontier 17: SAP Logon replacement SLA, GOST/MChD 003 Gleamler NIF, and 3-tier AI sandbox", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/workflow" => %{"get" => %{"summary" => "Frontier 18: CORP Открытая СЭД registration card, document editor, approval sheet, and resolution control", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/distribution_gate" => %{"get" => %{"summary" => "Frontier 19: Exemplar hash match, distribution list completeness, and restricted access recipient gate", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/crew_briefing" => %{"get" => %{"summary" => "Frontier 20: CORP shift crew briefing admission lock, 72h offline sync, and facility technological act acknowledgment", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/smart_normative" => %{"get" => %{"summary" => "Frontier 21: SMART order supersede cascade, text-to-JSON parameter verification, and cross-ref integrity", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/workload/feasibility" => %{"get" => %{"summary" => "Frontier 22: Human WIP capacity feasibility, anti-rubber-stamping 100+ tasks detector, and context-switch bound", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/workload/goal_seek" => %{"get" => %{"summary" => "Frontier 23: Goal-Seek calm corridor [264..384 min] solver, MChD 003 AI batch safety, and Pareto task conservation", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/edo/medo_etran_clearing" => %{"get" => %{"summary" => "Frontier 24: FNS UPD 5.03 (Order 970@) + CPRR MChD 003, CORP B2B_CLEARING ELS subaccount 4.1 prepay, and MEDO FOIV gateway", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/admin/governance" => %{"get" => %{"summary" => "Frontier 25: Состояние Админ-панели СЭД, живых Feature Flags в :ets, матрицы замещения и Номенклатуры дел", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/admin/feature_flags" => %{"post" => %{"summary" => "Frontier 25: Верификация переключения Feature Flags и правил замещения И.О. с сохранением в :ets", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/core_services" => %{"get" => %{"summary" => "Прикладные сервисные функции СЭД (Слой II: Лист ознакомления, штрих-код ГОСТ, парсер протоколов, Протокол разногласий и Golden Corpus Shadow Mode)", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Выполнение прикладной функции СЭД и бенчмарка Golden Corpus без создания избыточных фронтиров", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/ux_redline_hierarchy" => %{"get" => %{"summary" => "Состояние Redline-Diff SMART-параметров, дерева Матрёшка резолюций и конструктора маршрутов (Фронтир №27)", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Верификация Redline-Diff, иерархии поручений и маршрутов согласования через Фронтир №27", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/structured_authoring" => %{"get" => %{"summary" => "Frontier 28: Zero-Formatting Structured Content Authoring AST and SemanticTemplateEngine", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Verify semantic AST without manual formatting via Frontier 28", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/simulation/monte_carlo_twin" => %{"get" => %{"summary" => "Frontier 29 (Laplace): Process Twin DO/POSLE delta, blast radius, and 10,000-run Monte-Carlo P99 & 10M+ AI swarm stability gate", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Run pre-signing Monte-Carlo simulation and process twin verification via Frontier 29", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/simulation/counterfactual_patch" => %{"get" => %{"summary" => "Frontier 30 (Aegis & Laplace): Inverse Counterfactual Process Patch Synthesizer and 30-day Time-Travel Wave simulator", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Synthesize and verify counterfactual process patch and 30-day wave stability via Frontier 30", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/security/ten_attack_vectors" => %{"get" => %{"summary" => "Frontiers 31 & 32: 10 real-world adversarial attack-vector gates (ATK-01..ATK-10) and honest 50k pilot cost model", "responses" => %{"200" => %{"description" => "OK"}}}, "post" => %{"summary" => "Verify operation against all 10 adversarial attack vectors (Frontiers 31 & 32)", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/storage/longevity_20yr" => %{"get" => %{"summary" => "Frontier #7 20-Year Longevity Bitemporal & OAIS Capsule", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/easd/archival_epk" => %{"get" => %{"summary" => "Frontier 26: Архивное делопроизводство, экспертиза ценности ЭПК, описи дел и акты о выделении к уничтожению (Типовой регламент СЭД разд. 6)", "responses" => %{"200" => %{"description" => "OK"}}}},
        "/api/events/stream" => %{"get" => %{"summary" => "Dual-App Server (:4000) <-> Client (:4001) SSE real-time synchronization stream", "responses" => %{"200" => %{"description" => "OK"}}}}
      }
    }

    json_resp(conn, 200, schema)
  end

  post "/api/agent/draft" do
    params = conn.body_params
    role_key = Map.get(params, "role_id", "caesar")
    role_info = Map.get(@roles, role_key, @roles["caesar"])

    instruction =
      Map.get(
        params,
        "instruction",
        "Срочно пропустить состав через Галлию с загрузкой 92% и интервалом 2 минуты на 220 тыс"
      )

    supervisor_mandate = %{
      mandate_id: role_info.mandate_id,
      signer_name: role_info.signer_name,
      role: role_info.role,
      home_unit: role_info.home_unit,
      evectio_valid: true
    }

    case AgentWorker.draft_with_self_repair(instruction, supervisor_mandate) do
      {:ok, result} ->
        json_resp(conn, 200, %{result: "ready_for_signature", data: result})

      {:needs_human, info} ->
        json_resp(conn, 200, %{result: "needs_human", data: info})
    end
  end

  post "/api/dispatch" do
    params = conn.body_params
    role_key = Map.get(params, "role_id", "caesar")
    role_info = Map.get(@roles, role_key, @roles["caesar"])

    evectio_valid = Map.get(params, "evectio_valid", true) in [true, "true", "on", 1]
    actor_mode = Map.get(params, "actor_kind", "human")

    actor_kind =
      if actor_mode == "ai_agent" do
        {:ai_agent, role_info.role, 500_000}
      else
        :human
      end

    signer_name =
      if actor_mode == "ai_agent" do
        "Цифровой референт (" <> role_info.signer_name <> ")"
      else
        role_info.signer_name
      end

    mandate = %{
      mandate_id: role_info.mandate_id,
      signer_name: signer_name,
      role: role_info.role,
      home_unit: role_info.home_unit,
      actor_kind: actor_kind,
      evectio_valid: evectio_valid
    }

    doc_type = Map.get(params, "doc_type", "cui_capacity")

    payload =
      case doc_type do
        "cim_consignment" ->
          %{
            type: :cim_consignment,
            cargo: Map.get(params, "cargo", "Груз международного сообщения CIM"),
            axle_x10: parse_int(Map.get(params, "axle_x10"), 210),
            is_rid: Map.get(params, "is_rid", false) in [true, "true", "on", 1],
            un_code: Map.get(params, "un_code", "")
          }

        "irs_settlement" ->
          %{
            type: :irs_settlement,
            period: Map.get(params, "period", "1721 Q4"),
            contract_max: parse_int(Map.get(params, "contract_max"), 500_000)
          }

        _ ->
          %{
            type: :cui_capacity,
            corridor: Map.get(params, "corridor", "Санкт-Петербург — Шлиссельбург"),
            util_pct: parse_int(Map.get(params, "util_pct"), 75),
            headway_min: parse_int(Map.get(params, "headway_min"), 5)
          }
      end

    sla_policy =
      case {Map.get(params, "ack_sla_hours"), Map.get(params, "retention_years")} do
        {nil, nil} -> nil
        {hrs, yrs} -> %{ack_sla_hours: parse_int(hrs, 24), retention_years: parse_int(yrs, 10)}
      end

    doc_map = %{
      doc_id: Map.get(params, "doc_id", "DOC-#{:erlang.unique_integer([:positive])}"),
      title: Map.get(params, "title", "Директива Cursus Publicus"),
      amount_sesterces: parse_int(Map.get(params, "amount_sesterces"), 150_000),
      parent_doc_id: Map.get(params, "parent_doc_id"),
      sla_policy: sla_policy,
      classification: Map.get(params, "classification", :internal_use),
      payload: payload
    }

    expected_fp = Map.get(params, "expected_fingerprint")

    target_units =
      case Map.get(params, "target_units") do
        list when is_list(list) and list != [] -> list
        _ -> ["PROV-GALLIA", "PROV-HISPANIA", "PROV-SYRIA", "PROV-AEGYPTUS"]
      end

    case DocumentActor.sign_and_broadcast(DocumentActor, mandate, doc_map, target_units, expected_fp) do
      # Fail-Closed: хранилище недоступно — 503, без фантомной записи в ETS.
      {:error, reason} when reason in [:postgres_unavailable] ->
        json_resp(conn, 503, %{
          error: "storage_unavailable",
          detail: "Хранилище Tier 3 недоступно. Документ не сохранён.",
          allowed: false,
          reason_codes: ["STORAGE-UNAVAILABLE"],
          hint: "Проверьте DATABASE_URL и доступность PostgreSQL, затем повторите."
        })

      {:ok, record} ->
        json_resp(conn, 200, %{
          result: "broadcasted",
          allowed: true,
          doc_id: record.doc_id,
          reason_codes: [],
          hint: "Документ прошёл все фронтиры и разослан адресатам.",
          document: record
        })

      {:quarantine, record} ->
        codes =
          record
          |> Map.get(:violations, [])
          |> Enum.map(& &1.regulation_code)
          |> Enum.uniq()

        json_resp(conn, 200, %{
          result: "quarantined",
          allowed: false,
          doc_id: record.doc_id,
          reason_codes: codes,
          hint: quarantine_hint(codes),
          document: record
        })
    end
  end

  post "/api/acknowledge" do
    params = conn.body_params
    doc_id = Map.get(params, "doc_id", "")
    role_key = Map.get(params, "role_id", "gallia")
    role_info = Map.get(@roles, role_key, @roles["gallia"])

    status =
      case Map.get(params, "status", "acknowledged") do
        "disputed" -> :disputed
        _ -> :acknowledged
      end

    note = Map.get(params, "note", "Получено и принято к исполнению в подразделении")

    case DocumentActor.acknowledge_receipt(
           DocumentActor,
           doc_id,
           role_info.unit_code,
           "#{role_info.signer_name} (#{role_info.unit_code})",
           status,
           note
         ) do
      {:ok, updated} ->
        json_resp(conn, 200, %{result: "ok", document: updated})

      {:error, reason} ->
        json_resp(conn, 404, %{result: "error", reason: reason})
    end
  end

  post "/api/revoke" do
    params = conn.body_params
    doc_id = Map.get(params, "doc_id", "")
    role_key = Map.get(params, "role_id", "caesar")
    role_info = Map.get(@roles, role_key, @roles["caesar"])
    reason = Map.get(params, "reason", "Отозвано решением Центра")

    case DocumentActor.revoke_document(DocumentActor, doc_id, role_info.signer_name, reason) do
      {:ok, doc, cascaded_ids} ->
        json_resp(conn, 200, %{result: "revoked", document: doc, cascaded_suspended: cascaded_ids})

      {:error, :legal_hold_active, violations, doc} ->
        json_resp(conn, 423, %{result: "blocked_by_legal_hold", violations: violations, document: doc})

      {:error, err} ->
        json_resp(conn, 404, %{result: "error", reason: err})
    end
  end

  post "/api/legal_hold" do
    params = conn.body_params
    doc_id = Map.get(params, "doc_id", "")
    active = Map.get(params, "active", true) in [true, "true", "on", 1]
    role_key = Map.get(params, "role_id", "caesar")
    role_info = Map.get(@roles, role_key, @roles["caesar"])
    reason = Map.get(params, "reason", "Судебно-арбитражное удержание (Legal Hold)")

    case DocumentActor.set_legal_hold(DocumentActor, doc_id, active, role_info.signer_name, reason) do
      {:ok, updated} ->
        json_resp(conn, 200, %{result: "ok", document: updated})

      {:error, err} ->
        json_resp(conn, 404, %{result: "error", reason: err})
    end
  end

  get "/api/admin/governance" do
    res = FrontierDoc.Admin.AdminFeatureGovernanceEngine.verify_governance(%{
      "toggle_id" => "FF-AI-COPILOT",
      "core_mandatory_frontiers_disabled" => 0,
      "has_admin_signature" => true,
      "toggled_by_ai" => false,
      "audit_reason" => "Плановая проверка панели администрирования СЭД Открытая СЭД v30",
      "substitution_active" => true,
      "principal_clearance_rank" => 4,
      "deputy_clearance_rank" => 4,
      "has_delegation_mchd" => true,
      "principal_same_as_deputy" => false
    })
    json_resp(conn, 200, res)
  end

  post "/api/admin/feature_flags" do
    res = FrontierDoc.Admin.AdminFeatureGovernanceEngine.verify_governance(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/easd/ux_redline_hierarchy" do
    res = FrontierDoc.Easd.EdmsUxRedlineHierarchyEngine.evaluate(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/easd/ux_redline_hierarchy" do
    res = FrontierDoc.Easd.EdmsUxRedlineHierarchyEngine.evaluate(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/easd/structured_authoring" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.EASD.SemanticTemplateEngine.evaluate_structured_authoring(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/easd/structured_authoring" do
    res = FrontierDoc.EASD.SemanticTemplateEngine.evaluate_structured_authoring(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/simulation/monte_carlo_twin" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Simulation.MonteCarloProcessTwinEngine.evaluate_monte_carlo_twin(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/simulation/monte_carlo_twin" do
    res = FrontierDoc.Simulation.MonteCarloProcessTwinEngine.evaluate_monte_carlo_twin(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/simulation/counterfactual_patch" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Simulation.CounterfactualPatchSynthesizerEngine.evaluate_counterfactual_patch(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/simulation/counterfactual_patch" do
    res = FrontierDoc.Simulation.CounterfactualPatchSynthesizerEngine.evaluate_counterfactual_patch(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/security/ten_attack_vectors" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/security/ten_attack_vectors" do
    res = FrontierDoc.Security.AgentThreatVectorsEngine.evaluate_ten_attack_vectors(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/easd/core_services" do
    res = FrontierDoc.Easd.EdmsCoreServices.evaluate_service(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/easd/core_services" do
    res = FrontierDoc.Easd.EdmsCoreServices.evaluate_service(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  get "/api/storage/longevity_20yr" do
    conn = fetch_query_params(conn)
    res = FrontierDoc.Storage.StorageEngine.evaluate_20yr_longevity_architecture(conn.query_params || %{})
    json_resp(conn, 200, res)
  end

  post "/api/storage/longevity_20yr" do
    res = FrontierDoc.Storage.StorageEngine.evaluate_20yr_longevity_architecture(conn.body_params || %{})
    json_resp(conn, 200, res)
  end

  # ─── v57.0.0 Слой II: реестр документации, ветки обсуждений и WebRTC P2P ───
  # Доверие SDP и авторство комментариев проверяются сервером (V57TrustGuard),
  # клиентские поля author_kind / signature в запросе не влияют на решение.
  get "/api/v1/dogfooding/documents" do
    conn = fetch_query_params(conn)
    status = to_string(Map.get(conn.query_params, "status", "all"))

    json_resp(conn, 200, %{
      documents: DogfoodingHub.list_documents(DogfoodingHub, status)
    })
  end

  post "/api/v1/dogfooding/documents" do
    case DogfoodingHub.register_document(DogfoodingHub, conn.body_params || %{}) do
      {:ok, doc} -> json_resp(conn, 201, %{document: doc})
      {:error, reason} -> json_resp(conn, 400, %{error: Atom.to_string(reason)})
    end
  end

  get "/api/v1/dogfooding/documents/:doc_id/discussions" do
    comments = DogfoodingHub.list_comments(DogfoodingHub, conn.path_params["doc_id"])

    json_resp(conn, 200, %{comments: comments})
  end

  post "/api/v1/dogfooding/documents/:doc_id/discussions" do
    # author_kind формируется сервером из bearer-роли, подмена в JSON игнорируется.
    verified_auth = v57_verified_auth(conn)
    raw = Map.put(conn.body_params || %{}, "doc_id", conn.path_params["doc_id"])

    case DogfoodingHub.add_comment(DogfoodingHub, verified_auth, raw) do
      {:ok, comment} -> json_resp(conn, 201, %{comment: comment})
      {:error, reason} -> json_resp(conn, 400, %{error: Atom.to_string(reason)})
    end
  end

  post "/api/v1/dogfooding/diagnostics" do
    case DogfoodingHub.submit_diagnostic(DogfoodingHub, conn.body_params || %{}) do
      {:ok, record} -> json_resp(conn, 201, %{diagnostic: record})
    end
  end

  get "/api/v1/dogfooding/events/stream" do
    conn = fetch_query_params(conn)
    :ok = DogfoodingHub.subscribe(DogfoodingHub, self())

    conn =
      conn
      |> put_resp_content_type("text/event-stream")
      |> put_resp_header("cache-control", "no-cache")
      |> put_resp_header("connection", "keep-alive")
      |> send_chunked(200)

    stream_dogfooding_sse(conn, parse_int(conn.query_params["frames"], 3))
  end

  # SDP проверяется внутри relay_sdp/3 через V57TrustGuard.verify_sdp_envelope/3
  # (Ed25519 + TTL + anti-replay nonce). Клиент не передаёт время и ключ пира.
  get "/api/v1/webrtc/rooms/:room_id/events" do
    conn = fetch_query_params(conn)
    room_id = conn.path_params["room_id"]
    peer_id = to_string(Map.get(conn.query_params, "peer_id", ""))

    case Base.decode64(to_string(Map.get(conn.query_params, "pub_key_b64", ""))) do
      {:ok, pub_key} when byte_size(pub_key) == 32 ->
        case WebRtcSignaling.join_room(WebRtcSignaling, room_id, peer_id, pub_key, self()) do
          {:ok, info} ->
            conn =
              conn
              |> put_resp_content_type("text/event-stream")
              |> put_resp_header("cache-control", "no-cache")
              |> put_resp_header("connection", "keep-alive")
              |> send_chunked(200)

            case chunk(conn, "event: room_joined\ndata: " <> Jason.encode!(info) <> "\n\n") do
              {:ok, conn} -> stream_webrtc_sse(conn, parse_int(conn.query_params["frames"], 3))
              {:error, _} -> conn
            end

          {:deny, reason} -> json_resp(conn, 403, %{error: Atom.to_string(reason)})
          {:error, reason} -> json_resp(conn, 400, %{error: Atom.to_string(reason)})
        end

      _ ->
        json_resp(conn, 400, %{error: "invalid_public_key"})
    end
  end

  post "/api/v1/webrtc/rooms/:room_id/sdp/offer" do
    v57_relay_sdp(conn, "offer")
  end

  post "/api/v1/webrtc/rooms/:room_id/sdp/answer" do
    v57_relay_sdp(conn, "answer")
  end

  match _ do
    send_resp(conn, 404, "Not found")
  end

  # ─── v53.0.0, T-01: честные пассивные счётчики (без фальшивых нулей) ───

  defp beam_compute_telemetry(audit_events) do
    active = :erlang.system_info(:process_count)

    queue_depth_max =
      :erlang.processes()
      |> Enum.reduce(0, fn pid, acc ->
        case Process.info(pid, :message_queue_len) do
          {:message_queue_len, depth} when is_integer(depth) -> max(acc, depth)
          _ -> acc
        end
      end)

    %{
      mode: "passive_v53",
      active_actors: active,
      turnstile_p99_ms: audit_interval_p99_ms(audit_events),
      queue_depth_max: queue_depth_max
    }
  end

  # Реальная evaluates-метрика: P99 интервалов между последовательными записями
  # аудита (Turntile). Если событий меньше двух — честный 0.0.
  defp audit_interval_p99_ms(audit_events) do
    stamps =
      audit_events
      |> Enum.map(&Map.get(&1, :ts_ms))
      |> Enum.filter(&is_integer/1)
      |> Enum.sort()

    if length(stamps) < 2 do
      0.0
    else
      gaps = Enum.chunk_every(stamps, 2, 1, :discard) |> Enum.map(fn [a, b] -> b - a end) |> Enum.sort()
      index = max(0, min(length(gaps) - 1, ceil(length(gaps) * 0.99) - 1))
      Float.round(Enum.at(gaps, index) / 1, 3)
    end
  end

  defp resolution_telemetry(docs) do
    Enum.reduce(docs, %{
      mode: "passive_v53",
      open_resolutions: 0,
      overdue_resolutions: 0,
      closed_resolutions: 0
    }, fn doc, acc ->
      status = Map.get(doc, :resolution_status) || Map.get(doc, "resolution_status")

      case status do
        "open" -> Map.update!(acc, :open_resolutions, &(&1 + 1))
        "in_progress" -> Map.update!(acc, :open_resolutions, &(&1 + 1))
        "overdue" -> Map.update!(acc, :overdue_resolutions, &(&1 + 1))
        "closed" -> Map.update!(acc, :closed_resolutions, &(&1 + 1))
        _ -> acc
      end
    end)
  end

  defp parse_int(val, _default) when is_integer(val), do: val

  defp parse_int(val, default) when is_binary(val) do
    case Integer.parse(val) do
      {num, _} -> num
      :error -> default
    end
  end

  defp parse_int(_, default), do: default

  # Незаданный эффект резолюций != нулевой: ROI считается только по явному числу.
  defp parse_optional_int(value) when is_binary(value) and value != "",
    do: parse_int(value, nil)

  defp parse_optional_int(_), do: nil

  defp bounded_int(value, default, min, max) do
    parsed = parse_int(value, default)
    if is_integer(parsed) and parsed >= min and parsed <= max, do: parsed, else: default
  end

  defp parse_grades(value) when is_binary(value) do
    value |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end

  defp parse_grades(_), do: []

  defp request_int(params, key, default) do
    case Map.get(params, key, default) do
      value when is_integer(value) -> value
      value when is_binary(value) ->
        case Integer.parse(value) do
          {number, ""} -> number
          _ -> :invalid
        end

      _ -> :invalid
    end
  end

  defp request_bool(params, key, default) do
    case Map.get(params, key, default) do
      value when is_boolean(value) -> value
      "true" -> true
      "false" -> false
      _ -> :invalid
    end
  end

  defp bad_int?(value), do: not is_integer(value) or value < 0

  defp preflight_request(params) when is_map(params) do
    duration = request_int(params, "duration_minutes", 30)
    confirmed = request_int(params, "confirmed", nil)
    required = request_int(params, "required", nil)
    duplicates = request_int(params, "duplicates", 0)
    agenda = request_bool(params, "agenda", true)
    effect = request_int(params, "linked_resolutions_effect_rub", 0)
    meeting_id = Map.get(params, "meeting_id", "")
    participants = Map.get(params, "participants", [])

    errors =
      []
      |> append_error(not is_binary(meeting_id), "INVALID_MEETING_ID")
      |> append_error(
        not is_integer(duration) or duration < 1 or duration > 480,
        "INVALID_DURATION_MINUTES"
      )
      |> append_error(bad_int?(confirmed), "INVALID_CONFIRMED")
      |> append_error(bad_int?(required), "INVALID_REQUIRED")
      |> append_error(bad_int?(duplicates), "INVALID_DUPLICATES")
      |> append_error(agenda == :invalid, "INVALID_AGENDA")
      |> append_error(bad_int?(effect), "INVALID_LINKED_RESOLUTIONS_EFFECT_RUB")
      |> append_error(not valid_preflight_participants?(participants), "INVALID_PARTICIPANTS")

    if errors == [] do
      {:ok,
       %{
         meeting_id: meeting_id,
         duration_minutes: duration,
         confirmed: confirmed,
         required: required,
         duplicates: duplicates,
         agenda: agenda,
         participants: participants,
         effect_rub: effect
       }}
    else
      {:error, errors}
    end
  end

  defp preflight_request(_), do: {:error, ["INVALID_REQUEST"]}

  defp append_error(errors, true, code), do: errors ++ [code]
  defp append_error(errors, false, _code), do: errors

  defp valid_preflight_participants?(participants) when is_list(participants) do
    Enum.all?(participants, fn
      participant when is_binary(participant) -> true
      participant when is_map(participant) -> true
      _ -> false
    end)
  end

  defp valid_preflight_participants?(_), do: false

  defp normalize_actor_kind(:human), do: "human"
  defp normalize_actor_kind(:human_official), do: "human"
  defp normalize_actor_kind({:ai_agent, _role, _limit}), do: "ai_agent"
  defp normalize_actor_kind(other) when is_binary(other), do: other
  defp normalize_actor_kind(_), do: "human"

  # v57: author_kind определяется только сервером из проверенного Bearer-токена
  # (роль из токена), никогда не из тела JSON. Список ролей ИИ — конфигурация сервера.
  defp v57_verified_auth(conn) do
    role = conn.assigns[:authenticated_role]

    if is_binary(role) and role in v57_ai_roles() do
      %{role: role, actor_kind: :ai_agent}
    else
      %{role: to_string(role || "anonymous"), actor_kind: :human}
    end
  end

  defp v57_ai_roles do
    System.get_env("FRONTIERDOC_V57_AI_ROLES", "laplace,agent_zed,zed,droid")
    |> String.split(",", trim: true)
  end

  defp v57_relay_sdp(conn, expected_type) do
    envelope = conn.body_params || %{}

    if to_string(Map.get(envelope, "sdp_type", "")) != expected_type do
      json_resp(conn, 400, %{error: "sdp_type_mismatch", expected: expected_type})
    else
      envelope = Map.put(envelope, "room_id", conn.path_params["room_id"])

      target =
        case Map.get(envelope, "target_peer_id") do
          nil -> :broadcast
          "broadcast" -> :broadcast
          other -> to_string(other)
        end

      case WebRtcSignaling.relay_sdp(WebRtcSignaling, envelope, target) do
        {:ok, result} -> json_resp(conn, 200, result)
        {:deny, reason} -> json_resp(conn, 403, %{error: Atom.to_string(reason)})
      end
    end
  end

  defp stream_dogfooding_sse(conn, 0), do: conn

  defp stream_dogfooding_sse(conn, remaining) do
    receive do
      {:dogfooding_event, kind, payload} ->
        frame =
          "event: dogfooding\ndata: " <>
            Jason.encode!(%{event: Atom.to_string(kind), payload: payload}) <> "\n\n"

        case chunk(conn, frame) do
          {:ok, conn} -> stream_dogfooding_sse(conn, remaining - 1)
          {:error, _} -> conn
        end
    after
      30_000 ->
        case chunk(conn, ": keepalive\n\n") do
          {:ok, conn} -> stream_dogfooding_sse(conn, remaining)
          {:error, _} -> conn
        end
    end
  end

  defp stream_webrtc_sse(conn, 0), do: conn

  defp stream_webrtc_sse(conn, remaining) do
    receive do
      {:webrtc_signal, kind, payload} ->
        frame =
          "event: webrtc_signal\ndata: " <>
            Jason.encode!(%{event: Atom.to_string(kind), payload: payload}) <> "\n\n"

        case chunk(conn, frame) do
          {:ok, conn} -> stream_webrtc_sse(conn, remaining - 1)
          {:error, _} -> conn
        end
    after
      30_000 ->
        case chunk(conn, ": keepalive\n\n") do
          {:ok, conn} -> stream_webrtc_sse(conn, remaining)
          {:error, _} -> conn
        end
    end
  end

  defp json_resp(conn, status, data) do
    conn
    |> put_resp_content_type("application/json; charset=utf-8")
    |> send_resp(status, Jason.encode!(data))
  end

  # UI читается из priv приложения: путь не зависит от рабочей директории,
  # поэтому работает и под systemd, и из mix release.
  defp sse_bump(field) do
    if :ets.whereis(@sse_stats) == :undefined do
      :ets.new(@sse_stats, [:named_table, :public, :set, write_concurrency: true])
      :ets.insert(@sse_stats, [{:frames, 0}, {:connections, 0}])
    end

    :ets.update_counter(@sse_stats, field, {2, 1}, {field, 0})
  end

  # Режим браузера: держим соединение, пока клиент не отключится.
  defp stream_sse_forever(conn, seq, last_sig \\ nil) do
    docs = DocumentActor.list_all_documents()
    audit_len = length(DocumentActor.list_audit_log())
    sig = {length(docs), audit_len}

    chunk_data =
      if seq == 1 or sig != last_sig do
        {chain_status, chain_len} = DocumentActor.verify_audit_chain()
        payload =
          Jason.encode!(%{
            event: "EDMS_SYNC_FRAME",
            seq: seq,
            documents_count: length(docs),
            merkle_blocks: chain_len,
            merkle_status: inspect(chain_status),
            ts_ms: System.system_time(:millisecond)
          })
        "event: edms_sync\ndata: #{payload}\n\n"
      else
        ": keepalive\n\n"
      end

    case chunk(conn, chunk_data) do
      {:ok, conn} ->
        if seq == 1 or sig != last_sig, do: sse_bump(:frames)
        Process.sleep(3000)
        stream_sse_forever(conn, seq + 1, sig)

      {:error, _} ->
        # Клиент закрыл соединение — штатное завершение.
        conn
    end
  end

  # Отправляет N кадров SSE с интервалом 1 с и закрывает поток.
  defp stream_sse(conn, 0, _seq), do: conn

  defp stream_sse(conn, remaining, seq) do
    docs = DocumentActor.list_all_documents()
    {chain_status, chain_len} = DocumentActor.verify_audit_chain()

    payload =
      Jason.encode!(%{
        event: "EDMS_SYNC_FRAME",
        seq: seq,
        documents_count: length(docs),
        merkle_blocks: chain_len,
        merkle_status: inspect(chain_status),
        ts_ms: System.system_time(:millisecond)
      })

    case chunk(conn, "event: edms_sync\ndata: #{payload}\n\n") do
      {:ok, conn} ->
        sse_bump(:frames)
        Process.sleep(1000)
        stream_sse(conn, remaining - 1, seq + 1)

      {:error, _} ->
        conn
    end
  end

  defp elem_or_empty(:ok), do: []
  defp elem_or_empty({:quarantine, violations}), do: Enum.map(violations, & &1.regulation_code)

  defp demo_meetings do
    [
      %{
        id: "1",
        aliases: ["СВ-2026-001"],
        rk_number: "РК-РАСП-2026-001",
        participants: [
          %{name: "Генерал-прокурор Правительствующего Сената", meeting_role: "Председатель", rsvp_status: "подтвердил", rsvp_ts: "2026-11-19T09:00:00Z"},
          %{name: "Президент Адмиралтейств-коллегии", meeting_role: "Докладчик", rsvp_status: "подтвердил", rsvp_ts: "2026-11-19T09:04:00Z"},
          %{name: "Президент Берг-коллегии", meeting_role: "Участник", rsvp_status: "ожидает", rsvp_ts: "—"},
          %{name: "Канцелярский помощник (ИИ)", meeting_role: "Секретарь (ИИ)", rsvp_status: "подтвердил", rsvp_ts: "2026-11-19T09:01:00Z"}
        ]
      }
    ]
  end

  defp demo_meeting_participants do
    [
      %{name: "Генерал-прокурор Правительствующего Сената", role: "Председатель", status: "confirmed", grade_code: "G-16", pii_token: "PII-TOKEN-M6-001"},
      %{name: "Президент Адмиралтейств-коллегии", role: "Докладчик", status: "confirmed", grade_code: "G-14", pii_token: "PII-TOKEN-M6-002"},
      %{name: "Президент Берг-коллегии", role: "Участник", status: "pending", grade_code: "G-13", pii_token: "PII-TOKEN-M6-003"},
      %{name: "Канцелярский помощник (ИИ)", role: "Секретарь (ИИ)", status: "confirmed", grade_code: "G-13", pii_token: "PII-TOKEN-M6-004"}
    ]
  end

  defp demo_vacation_requests do
    [
      %{employee: "Обер-секретарь канцелярии", period: "20.11 — 04.12", days: 15, status: "на рассмотрении", deputy: "Президент Камер-коллегии"},
      %{employee: "Губернатор Сибирской губернии", period: "01.10 — 10.10", days: 10, status: "утверждено", deputy: "Обер-секретарь канцелярии"}
    ]
  end

  # ─── Вложения: вспомогательные функции ───

  @max_attachment_bytes 10 * 1024 * 1024

  # Понятная подсказка по конкретным шифрам нарушений (Calm UI: без стектрейсов).
  # Демо-отпуск сотрудника EMP-001 (для проверки пересечения дат).
  defp demo_existing_vacation, do: %{start_day: 1, end_day: 10}

  defp has_deputy?(value) when is_binary(value), do: String.trim(value) != ""
  defp has_deputy?(_), do: true

  defp quarantine_hint(codes) do
    hints =
      Enum.map(codes, fn code ->
        case code do
          "AI-ANTISLOP-SIGNAL" -> "Уберите [TBD]/TODO и напишите содержательный заголовок (>= 12 символов)."
          "UIC-406-CAPACITY" -> "Снизьте загрузку участка до 1..85%."
          "UIC-406-HEADWAY" -> "Увеличьте межпоездной интервал до >= 4 минут."
          "CURSUS-DIPLOMA" -> "Проверьте срок и действительность дорожного мандата (Evectio)."
          "COTIF-CIM-UR" -> "Проверьте нагрузку на ось (<= 22,5 т) и код ООН."
          _ -> "Проверьте параметры документа по требованиям шифра " <> code <> "."
        end
      end)

    case hints do
      [] -> "Документ отклонён без расшифровки."
      _ -> Enum.join(hints, " ")
    end
  end

  defp safe_id?(value) when is_binary(value) and byte_size(value) > 0 and byte_size(value) <= 128 do
    Regex.match?(~r/^[a-zA-Z0-9_-]+$/, value)
  end

  defp safe_id?(_), do: false

  defp attachments_dir, do: FrontierDoc.Storage.StorageEngine.attachments_dir()

  defp attach_upload(conn, doc_id, %Plug.Upload{} = upload) do
    size = File.stat!(upload.path).size

    cond do
      size > @max_attachment_bytes ->
        json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: @max_attachment_bytes})

      true ->
        data = File.read!(upload.path)
        attach_binary(conn, doc_id, data, filename: upload.filename, content_type: upload.content_type)
    end
  end

  defp attach_binary(conn, doc_id, data, opts) do
    cond do
      byte_size(data) > @max_attachment_bytes ->
        json_resp(conn, 413, %{error: "payload_too_large", limit_bytes: @max_attachment_bytes})

      true ->
        att_id = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
        sha = :crypto.hash(:sha256, data) |> Base.encode16(case: :lower)

        dir = Path.join(attachments_dir(), doc_id)
        File.mkdir_p!(dir)

        # Никогда не используем клиентское имя в пути ФС: только <uuid>.bin.
        File.write!(Path.join(dir, att_id <> ".bin"), data)

        File.write!(
          Path.join(dir, att_id <> ".json"),
          Jason.encode!(%{
            filename: Keyword.get(opts, :filename, "upload.bin"),
            content_type: Keyword.get(opts, :content_type, "application/octet-stream"),
            sha256: sha,
            size: byte_size(data),
            uploaded_at: DateTime.utc_now() |> DateTime.to_iso8601()
          })
        )

        json_resp(conn, 201, %{
          att_id: att_id,
          doc_id: doc_id,
          filename: Keyword.get(opts, :filename, "upload.bin"),
          size: byte_size(data),
          sha256: sha
        })
    end
  end

  defp read_attachment_meta(doc_id, att_id) do
    path = Path.join([attachments_dir(), doc_id, att_id <> ".json"])

    case File.read(path) do
      {:ok, raw} -> Jason.decode!(raw) |> Map.new(fn {k, v} -> {String.to_atom(k), v} end)
      _ -> %{}
    end
  end

  defp file_size(dir, name) do
    case File.stat(Path.join(dir, name)) do
      {:ok, %{size: size}} -> size
      _ -> 0
    end
  end

  defp send_attachment(conn, data, meta) do
    filename = Map.get(meta, :filename, "attachment.bin")

    conn
    |> put_resp_content_type("application/octet-stream")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("content-disposition", ~s(attachment; filename="#{sanitize_filename(filename)}"))
    |> send_resp(200, data)
  end

  defp sanitize_filename(name) do
    name |> to_string() |> String.replace(~r/[^a-zA-Z0-9._-]/, "_") |> String.slice(0, 120)
  end

  defp mime_for(path) do
    case Path.extname(path) do
      ".mjs" -> "text/javascript"
      ".js" -> "text/javascript"
      ".css" -> "text/css"
      ".html" -> "text/html"
      ".map" -> "application/json"
      ".webmanifest" -> "application/manifest+json"
      ".svg" -> "image/svg+xml"
      ".png" -> "image/png"
      _ -> "application/octet-stream"
    end
  end

  defp safe_ui_static_path(segments) when is_list(segments) and segments != [] do
    forbidden =
      Enum.any?(segments, fn seg ->
        seg in ["", ".", ".."] or
          String.contains?(seg, ["..", "/", "\\", <<0>>]) or
          String.ends_with?(String.downcase(seg), [".ex", ".exs", ".env", ".pem", ".key"])
      end)

    if forbidden do
      :error
    else
      base = Path.expand(ui_dist_path(""))
      candidate = Path.expand(Path.join([base | segments]))

      if String.starts_with?(candidate, base <> "/") do
        {:ok, candidate}
      else
        :error
      end
    end
  end

  defp safe_ui_static_path(_), do: :error

  defp ui_dist_path(relative) do
    Path.join([Application.app_dir(:frontier_doc, "priv/ui"), relative])
  end

  defp ui_index_path do
    case Application.app_dir(:frontier_doc, "priv/ui/index.html") do
      path ->
        if File.exists?(path) do
          path
        else
          # Резерв: запуск из корня проекта без сборки релиза.
          Path.join(File.cwd!(), "priv/ui/index.html")
        end
    end
  end

  defp render_console_html do
    case File.read(ui_index_path()) do
      {:ok, html} ->
        html

      {:error, reason} ->
        Logger.error("Не удалось прочитать UI #{ui_index_path()}: #{inspect(reason)}")
        "<h1>FrontierDoc</h1><p>UI недоступен: priv/ui/index.html не найден</p>"
    end
  end
end
