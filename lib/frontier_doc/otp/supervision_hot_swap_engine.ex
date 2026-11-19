defmodule FrontierDoc.OTP.SupervisionHotSwapEngine do
  @moduledoc """
  Контур контроля живучести акторов BEAM (Mailbox Backpressure, Supervision Tree Restart Budget
  и Zero-Downtime Hot Code Upgrade `code_change/3` для долгоживущих процессов СЭД и парка автономных вагонов).
  Сквозным образом вызывает Фронтир #15 (`actor_supervision_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Проверяет состояние очередей акторов, бюджет перезапусков супервизора и готовность к горячему обновлению релиза"
  def evaluate_otp_resilience(params \\ %{}) do
    actor_id = Map.get(params, :actor_id, "ACTOR-CONVOY-709")
    mailbox_depth = Map.get(params, :mailbox_depth, 42)
    max_watermark = Map.get(params, :max_mailbox_watermark, 500)
    restarts = Map.get(params, :restarts_in_window, 1)
    max_restarts = Map.get(params, :max_restarts, 5)
    window_sec = Map.get(params, :window_seconds, 60)
    from_vsn = Map.get(params, :from_vsn, 20)
    to_vsn = Map.get(params, :to_vsn, 21)
    compatible = Map.get(params, :state_schema_compatible, true)

    gate_res =
      FrontierGate.verify_actor_supervision_and_hot_swap(
        actor_id,
        mailbox_depth,
        max_watermark,
        restarts,
        max_restarts,
        window_sec,
        from_vsn,
        to_vsn,
        compatible
      )

    %{
      actor_id: actor_id,
      mailbox_depth: mailbox_depth,
      max_mailbox_watermark: max_watermark,
      mailbox_utilization_pct: Float.round(mailbox_depth / max(max_watermark, 1) * 100.0, 1),
      restarts_in_window: restarts,
      max_restarts: max_restarts,
      window_seconds: window_sec,
      hot_upgrade_transition: "v#{from_vsn} -> v#{to_vsn}",
      state_schema_compatible: compatible,
      frontier_15_status: gate_res
    }
  end
end
