defmodule FrontierDoc.EASD.CrewBriefingTraEngine do
  @moduledoc """
  Шлюз сквозной доставки оперативных телеграмм с отметкой «Инструктаж» и изменений ТРА
  железнодорожных станций из Открытая СЭД Корпорация «Синтез» в автоматизированные системы АСОУ, АРМ Персонала,
  АС-Телеметрия и АС-График по Стандарту предсменного допуска персонала (ISO 45001) (пп. 6.8–6.11, 7.1).
  Вызывает Фронтир #20 (`crew_briefing_tra_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует допуск локомотивной бригады на явку, 72ч резервный ввод и квитирование ТРА станции"
  def evaluate_crew_briefing_tra(params \\ %{}) do
    telegram_id = Map.get(params, :telegram_id, "ТЛГ-ЦД-ИНСТР-1346")
    requires_briefing = Map.get(params, :requires_briefing, true)
    crew_briefed = Map.get(params, :crew_briefed_ack, true)
    deadline_expired = Map.get(params, :deadline_expired, false)

    station_code = Map.get(params, :station_code, "СТ-УЖУР-ОЦ-2")
    etso_online = Map.get(params, :etso_online, true)
    hours_since_log = Map.get(params, :hours_since_paper_log, 12)
    entered_in_arm = Map.get(params, :entered_in_arm, true)

    total_depots = Map.get(params, :total_attached_depots, 4)
    acked_depots = Map.get(params, :acked_depots, 4)
    tra_activated = Map.get(params, :tra_activated, true)

    gate_res =
      FrontierGate.verify_crew_briefing_tra_gate(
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
      )

    %{
      crew_briefing_gate: %{
        telegram_id: telegram_id,
        requires_briefing: requires_briefing,
        crew_briefed_ack: crew_briefed,
        deadline_expired: deadline_expired,
        yavka_allowed: not (requires_briefing and not crew_briefed and deadline_expired)
      },
      offline_72h_sync: %{
        station_code: station_code,
        etso_online: etso_online,
        hours_since_paper_log: hours_since_log,
        entered_in_arm: entered_in_arm
      },
      tra_station_amendment: %{
        station_code: station_code,
        total_attached_depots: total_depots,
        acked_depots: acked_depots,
        tra_activated: tra_activated,
        target_parameter_node90100_dcs2: 80.5
      },
      connected_systems: ["АСОУ", "АРМ Персонала", "АРМ Персонала ПРИГ", "АС-Телеметрия", "АС-График", "АС Инструктаж"],
      frontier_20_status: gate_res
    }
  end
end
