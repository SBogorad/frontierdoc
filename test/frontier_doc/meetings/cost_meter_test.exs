defmodule FrontierDoc.Meetings.CostMeterTest do
  use ExUnit.Case, async: true
  import Plug.Test
  import Plug.Conn

  alias FrontierDoc.Meetings.CostMeter
  alias FrontierDoc.Web.Router

  defp person(grade_code, status \\ "confirmed") do
    %{grade_code: grade_code, status: status, pii_token: "PII-TOKEN-TEST"}
  end

  defp normal_input(overrides) do
    Map.merge(
      %{
        meeting_id: "СВ-2026-001",
        confirmed: 5,
        required: 4,
        duplicates: 0,
        agenda: true,
        elapsed_seconds: 600,
        reglament_seconds: 1800,
        grade_codes: ["G-16", "G-14", "G-13"]
      },
      overrides
    )
  end

  test "ставка G-16" do
    assert CostMeter.grade_rate_rub("G-16") == 48_000
  end

  test "ставка G-14" do
    assert CostMeter.grade_rate_rub("G-14") == 34_000
  end

  test "ставка G-13" do
    assert CostMeter.grade_rate_rub("G-13") == 24_100
  end

  test "неизвестный грейд не добавляет стоимость" do
    assert CostMeter.grade_rate_rub("G-99") == 0
  end

  test "подтверждённый участник учитывается" do
    assert CostMeter.total_hourly_rate_rub([person("G-16")]) == 48_000
  end

  test "ожидающий участник не учитывается" do
    assert CostMeter.total_hourly_rate_rub([person("G-16", "pending")]) == 0
  end

  test "статус подтвердил из ДО тоже учитывается" do
    assert CostMeter.total_hourly_rate_rub([person("G-14", "подтвердил")]) == 34_000
  end

  test "стоимость за полчаса по одному грейду" do
    assert CostMeter.current_cost_rub([person("G-16")], 1800) == 24_000
  end

  test "округление стоимости вверх до рубля" do
    assert CostMeter.current_cost_rub([person("G-13")], 1) == 7
  end

  test "отрицательная длительность не даёт отрицательную стоимость" do
    assert CostMeter.current_cost_rub([person("G-16")], -10) == 0
  end

  test "темп сгорания по смешанным грейдам" do
    assert CostMeter.burn_rate_per_min_rub([person("G-16"), person("G-13")]) == 1_202
  end

  test "метрики не содержат персональных данных" do
    metrics = CostMeter.meeting_metrics([person("G-16")], 600, 1800, nil)
    refute Map.has_key?(metrics, :name)
    refute Map.has_key?(metrics, :salary_rub)
    assert is_nil(metrics.meeting_roi)
  end

  test "переработка при длительности больше регламента" do
    assert CostMeter.meeting_metrics([person("G-16")], 1801, 1800, nil).overtime == true
  end

  test "переработки нет при равных длительности и регламенте" do
    assert CostMeter.meeting_metrics([person("G-16")], 1800, 1800, nil).overtime == false
  end

  test "ROI считается из эффекта и стоимости" do
    metrics = CostMeter.meeting_metrics([person("G-16")], 1800, 1800, 48_000)
    assert metrics.meeting_roi == 2.0
  end

  test "preflight не требует совещания, когда условия сошлись" do
    decision = CostMeter.preflight(normal_input(%{}))
    assert decision.need_meeting == false
    assert decision.reason_code == "УСЛОВИЯ_УЖЕ_СХОДЯТСЯ"
    assert decision.reason =~ "Совещание можно не проводить"
  end

  test "preflight считает экономию по полному регламенту" do
    assert CostMeter.preflight(normal_input(%{})).zero_meeting_saving_rub == 53_050
  end

  test "preflight считает текущую стоимость по грейдам" do
    assert CostMeter.preflight(normal_input(%{})).cost_rub == 17_683
  end

  test "preflight: только нехватка кворума" do
    decision = CostMeter.preflight(normal_input(%{confirmed: 3}))
    assert decision.need_meeting == true
    assert decision.reason_code == "КВОРУМ_НЕ_СОБРАН"
  end

  test "preflight: только повторные подтверждения" do
    decision = CostMeter.preflight(normal_input(%{duplicates: 1}))
    assert decision.need_meeting == true
    assert decision.reason_code == "ПОВТОРНЫЕ_ПОДТВЕРЖДЕНИЯ"
  end

  test "preflight: только отсутствие повестки" do
    decision = CostMeter.preflight(normal_input(%{agenda: false}))
    assert decision.need_meeting == true
    assert decision.reason_code == "ПОВЕСТКА_НЕ_ГОТОВА"
  end

  test "preflight: только превышение регламента" do
    decision = CostMeter.preflight(normal_input(%{elapsed_seconds: 1801}))
    assert decision.need_meeting == true
    assert decision.reason_code == "РЕГЛАМЕНТ_ПРЕВЫШЕН"
  end

  test "preflight: только низкая отдача" do
    decision = CostMeter.preflight(normal_input(%{linked_resolutions_effect_rub: 1}))
    assert decision.need_meeting == true
    assert decision.reason_code == "НИЗКАЯ_ОТДАЧА"
  end

  test "preflight: эффект равен стоимости — отдача нормальная" do
    decision = CostMeter.preflight(normal_input(%{linked_resolutions_effect_rub: 17_683}))
    assert decision.need_meeting == false
    assert decision.meeting_roi == 1.0
  end

  test "preflight принимает грейды строкой через запятую" do
    decision = CostMeter.preflight(normal_input(%{grade_codes: "G-16,G-14,G-13"}))
    assert decision.cost_rub == 17_683
  end

  test "preview: точная стоимость двух подтверждённых грейдов" do
    preview = CostMeter.preview(30, ["G-16", "G-14"])

    assert preview.cost_rub == 41_000
    assert preview.burn_rate_per_min_rub == 1_367
    assert preview.reglament_seconds == 1_800
    assert preview.elapsed_seconds == 1_800
    assert preview.overtime == false
    assert preview.participant_grades == ["G-16", "G-14"]
  end

  test "preview: ожидающие и отказавшиеся не влияют на стоимость" do
    participants = [
      %{"grade_code" => "G-16", "status" => "confirmed"},
      %{"grade_code" => "G-14", "status" => "pending"},
      %{"grade_code" => "G-13", "status" => "declined"}
    ]

    preview = CostMeter.preview(60, participants)
    assert preview.participant_grades == ["G-16"]
    assert preview.cost_rub == 48_000
  end

  test "preview: переработка фиксируется по явным elapsed_seconds" do
    assert CostMeter.preview(30, ["G-16"], 1_800, 0).overtime == false
    assert CostMeter.preview(30, ["G-16"], 1_801, 0).overtime == true
  end

  test "preview: нулевой эффект даёт ROI 0.0, а ненулевой округляется в копейках" do
    assert CostMeter.preview(30, ["G-16", "G-14"], 1_800, 0).meeting_roi == 0.0
    assert CostMeter.preview(30, ["G-16", "G-14"], 1_800, 250_000).meeting_roi == 6.1
  end

  test "call_decision: сходимость и все три причины" do
    assert CostMeter.call_decision(%{confirmed: 5, required: 4, duplicates: 0, agenda: true}) ==
             %{
               call_needed: false,
               reason_codes: []
             }

    assert CostMeter.call_decision(%{confirmed: 3, required: 4, duplicates: 2, agenda: false}) ==
             %{
               call_needed: true,
               reason_codes: ["QUORUM_NOT_READY", "DUPLICATE_RSVP", "NO_AGENDA"]
             }
  end

  defp post_preflight(payload) do
    conn(:post, "/api/meetings/preflight", Jason.encode!(payload))
    |> put_req_header("content-type", "application/json")
    |> Router.call(Router.init([]))
  end

  test "POST /api/meetings/preflight: сходящиеся условия не требуют созвона" do
    conn =
      post_preflight(%{
        "meeting_id" => "MB-001",
        "duration_minutes" => 30,
        "confirmed" => 5,
        "required" => 4,
        "participants" => [
          %{"grade_code" => "G-16", "status" => "confirmed"},
          %{"grade_code" => "G-14", "status" => "confirmed"},
          %{"grade_code" => "G-13", "status" => "pending"}
        ]
      })

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)

    assert body == %{
             "meeting_id" => "MB-001",
             "frontier" => 18,
             "code" => "EASD-MEETING-QUORUM-IDEMPOTENT-CONFIRM",
             "call_needed" => false,
             "reason_codes" => [],
             "cost_rub" => 41_000,
             "burn_rate_per_min_rub" => 1_367,
             "reglament_seconds" => 1_800,
             "elapsed_seconds" => 1_800,
             "overtime" => false,
             "linked_resolutions_effect_rub" => 0,
             "meeting_roi" => 0.0,
             "participant_grades" => ["G-16", "G-14"],
             "duration_minutes" => 30,
             "confirmed" => 5,
             "required" => 4,
             "duplicates" => 0,
             "agenda" => true
           }
  end

  test "POST /api/meetings/preflight: стоимость не влияет на кворум" do
    conn =
      post_preflight(%{
        "meeting_id" => "MB-002",
        "duration_minutes" => 480,
        "confirmed" => 3,
        "required" => 4,
        "duplicates" => 1,
        "agenda" => false,
        "linked_resolutions_effect_rub" => 1_000_000,
        "participants" => [
          %{"grade_code" => "G-16", "status" => "confirmed"},
          %{"grade_code" => "G-14", "status" => "declined"}
        ]
      })

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)
    assert body["call_needed"] == true
    assert body["reason_codes"] == ["QUORUM_NOT_READY", "DUPLICATE_RSVP", "NO_AGENDA"]
    assert body["participant_grades"] == ["G-16"]
    assert body["cost_rub"] == 384_000
    assert body["meeting_roi"] == 2.6
  end

  test "POST /api/meetings/preflight: некорректная длительность даёт 400" do
    conn =
      post_preflight(%{
        "meeting_id" => "MB-003",
        "duration_minutes" => 481,
        "confirmed" => 5,
        "required" => 4,
        "participants" => []
      })

    assert conn.status == 400

    assert Jason.decode!(conn.resp_body) == %{
             "error" => "INVALID_REQUEST",
             "reason_codes" => ["INVALID_DURATION_MINUTES"]
           }
  end

  test "GET /api/meetings: новые поля стоимости из duration_minutes и grades" do
    conn =
      conn(:get, "/api/meetings?duration_minutes=15&grades=G-16,G-14")
      |> Router.call(Router.init([]))

    assert conn.status == 200
    body = Jason.decode!(conn.resp_body)

    assert body["duration_minutes"] == 15
    assert body["reglament_seconds"] == 900
    assert body["elapsed_seconds"] == 900
    assert body["cost_rub"] == 20_500
    assert body["burn_rate_per_min_rub"] == 1_367
    assert body["participant_grades"] == ["G-16", "G-14"]
    assert body["current_cost_rub"] == 20_500
    assert body["status"] == "ok"
    assert is_list(body["participants"])
  end
end
