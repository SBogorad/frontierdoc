defmodule FrontierDoc.Web.Handlers.Meetings do
  @moduledoc """
  Контур «Совещания (M1–M6) и отпуска (V1–V3)»: проверки кворума и пересечений
  идут через ядро Gleam (Фронтиры №18 и №25), стоимость совещания — `CostMeter`.

  Вынесен из `FrontierDoc.Web.Router` (v63, Hermes, шаг 3 разрезки) без
  изменения URL, методов, статус-кодов и формата ответов. В ответах нет
  ПДн: только `grade_code`, ставки грейдов и `pii_token` (152-ФЗ / ст. 88 ТК РФ).
  """
  import Plug.Conn
  import FrontierDoc.Web.RouterHelpers
  alias FrontierDoc.Meetings.CostMeter

  @doc "GET /api/meetings/preflight — чистое решение «нулевое совещание» без персональных данных."
  def preflight_get(conn) do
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

  @doc """
  POST /api/meetings/preflight — M6 «нулевое совещание» для кнопки в АРМ.
  Решение по кворуму и стоимость считаются раздельно; в ответе нет имён, окладов и другой ПДн.
  """
  def preflight_post(conn) do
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

  @doc "GET /api/meetings — кворум, онлайн-счётчик стоимости (M6) и ROI связанных резолюций."
  def index(conn) do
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

  @doc "POST /api/meetings — проверка кворума по телу формы (контракт Lustre)."
  def create(conn) do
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

  @doc "GET /api/meetings/:meeting_id/participants.docx — M5: список участников совещания в .docx."
  def participants_docx(conn) do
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
            |> put_resp_content_type("application/vnd.openxmlformats-officedocument.wordprocessingml.document")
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

  @doc "GET /api/vacations — отсутствие пересечений отпусков и готовность заместителя (Фронтир №25)."
  def vacations_index(conn) do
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

  @doc "POST /api/vacations — контракт формы Lustre: start_day / end_day / deputy."
  def vacations_create(conn) do
    params = conn.body_params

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

  # ─── Внутренние ───

  defp elem_or_empty(:ok), do: []
  defp elem_or_empty({:quarantine, violations}), do: Enum.map(violations, & &1.regulation_code)

  defp parse_grades(value) when is_binary(value) do
    value |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.reject(&(&1 == ""))
  end

  defp parse_grades(_), do: []

  defp request_int(params, key, default) do
    case Map.get(params, key, default) do
      value when is_integer(value) ->
        value

      value when is_binary(value) ->
        case Integer.parse(value) do
          {number, ""} -> number
          _ -> :invalid
        end

      _ ->
        :invalid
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

  defp demo_meetings do
    [
      %{
        id: "1",
        aliases: ["СВ-2026-001"],
        rk_number: "РК-РАСП-2026-001",
        participants: [
          %{
            name: "Генерал-прокурор Правительствующего Сената",
            meeting_role: "Председатель",
            rsvp_status: "подтвердил",
            rsvp_ts: "2026-11-19T09:00:00Z"
          },
          %{
            name: "Президент Адмиралтейств-коллегии",
            meeting_role: "Докладчик",
            rsvp_status: "подтвердил",
            rsvp_ts: "2026-11-19T09:04:00Z"
          },
          %{name: "Президент Берг-коллегии", meeting_role: "Участник", rsvp_status: "ожидает", rsvp_ts: "—"},
          %{
            name: "Канцелярский помощник (ИИ)",
            meeting_role: "Секретарь (ИИ)",
            rsvp_status: "подтвердил",
            rsvp_ts: "2026-11-19T09:01:00Z"
          }
        ]
      }
    ]
  end

  defp demo_meeting_participants do
    [
      %{
        name: "Генерал-прокурор Правительствующего Сената",
        role: "Председатель",
        status: "confirmed",
        grade_code: "G-16",
        pii_token: "PII-TOKEN-M6-001"
      },
      %{
        name: "Президент Адмиралтейств-коллегии",
        role: "Докладчик",
        status: "confirmed",
        grade_code: "G-14",
        pii_token: "PII-TOKEN-M6-002"
      },
      %{
        name: "Президент Берг-коллегии",
        role: "Участник",
        status: "pending",
        grade_code: "G-13",
        pii_token: "PII-TOKEN-M6-003"
      },
      %{
        name: "Канцелярский помощник (ИИ)",
        role: "Секретарь (ИИ)",
        status: "confirmed",
        grade_code: "G-13",
        pii_token: "PII-TOKEN-M6-004"
      }
    ]
  end

  defp demo_vacation_requests do
    [
      %{
        employee: "Обер-секретарь канцелярии",
        period: "20.11 — 04.12",
        days: 15,
        status: "на рассмотрении",
        deputy: "Президент Камер-коллегии"
      },
      %{
        employee: "Губернатор Сибирской губернии",
        period: "01.10 — 10.10",
        days: 10,
        status: "утверждено",
        deputy: "Обер-секретарь канцелярии"
      }
    ]
  end

  # Демо-отпуск сотрудника EMP-001 (для проверки пересечения дат).
  defp demo_existing_vacation, do: %{start_day: 1, end_day: 10}

  defp has_deputy?(value) when is_binary(value), do: String.trim(value) != ""
  defp has_deputy?(_), do: true
end
