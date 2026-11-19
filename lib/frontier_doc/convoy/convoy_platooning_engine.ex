defmodule FrontierDoc.Convoy.ConvoyPlatooningEngine do
  @moduledoc """
  Движок М2М-документооборота и верификации динамических конвоев самоходных вагонов
  (документ 15: «Национальный парк автономных самоходных вагонов / Склад Amazon на рельсах»).
  Связывает примыкание на ходу (Dynamic Tail-Join), отцепку на полосу торможения (Tail Peel-Off)
  и микро-клиринг за аэродинамическую тень с Фронтиром №14 ядра Gleam (`convoy_platooning_frontier.gleam`).
  """
  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Проверяет манёвр примыкания, отцепки и расчёт аэродинамического бонуса через Фронтир №14 Gleam"
  def evaluate_convoy_maneuver(params \\ %{}) do
    convoy_speed = Map.get(params, :convoy_speed_kmh, 75)
    join_speed = Map.get(params, :joining_speed_kmh, 74)
    gap_m = Map.get(params, :gap_meters, 6)
    min_gap_m = Map.get(params, :min_safe_gap_meters, 4)

    clear_sec = Map.get(params, :time_to_clear_switch_sec, 12)
    margin_sec = Map.get(params, :safety_margin_sec, 8)
    headway_sec = Map.get(params, :following_convoy_headway_sec, 30)

    saved_kwh = Map.get(params, :energy_saved_kwh, 420)
    bonus_pct = Map.get(params, :slipstream_bonus_pct, 35)

    verdict =
      case FrontierGate.verify_convoy_platooning(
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
        :ok -> %{status: "m2m_permit_granted", violations: []}
        {:quarantine, errs} -> %{status: "quarantined_safety_lock", violations: errs}
      end

    lead_car_bonus_hs = div(saved_kwh * bonus_pct * 15, 100)

    %{
      convoy_speed_kmh: convoy_speed,
      joining_speed_kmh: join_speed,
      virtual_coupling_gap_m: gap_m,
      switch_clearance_total_sec: clear_sec + margin_sec,
      following_headway_sec: headway_sec,
      energy_saved_kwh: saved_kwh,
      slipstream_bonus_pct: bonus_pct,
      lead_car_clearing_bonus_hs: lead_car_bonus_hs,
      gleam_frontier_14_verdict: verdict
    }
  end
end
