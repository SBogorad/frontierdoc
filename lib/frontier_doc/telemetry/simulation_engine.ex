defmodule FrontierDoc.Telemetry.SimulationEngine do
  @moduledoc """
  Движок дискретно-событийной симуляции документооборота (DES) и предиктивной оценки рисков SLA / Кворума / Бюджета
  (Дорожная карта FrontierDoc — Этап 3: OCEL 2.0 + ECM Process Simulation).
  Рассчитывает:
  - Резерв времени до истечения регламентного SLA квитирования подразделением (24 ч / MOREQ-SLA-ACK-24H);
  - Прогресс достижения кворума согласования по провинциям и риск эскалации коллизий;
  - Срок обязательного архивного хранения в соответствии с ISO 15489 (ISO15489-RETENTION-YEARS);
  - Кумулятивное освоение бюджетов родительских договоров в графе DAG (UIC-IRS-30301-CUMULATIVE).
  """

  @max_sla_hours 24

  @doc "Выполняет предиктивное моделирование (What-If DES) по всем активным документам и пакетам СЭД"
  def simulate_network_state(documents) do
    broadcasted = Enum.filter(documents, &(&1.status == :broadcasted))

    workflow_metrics =
      broadcasted
      |> Enum.map(fn doc ->
        deliveries = Map.get(doc, :deliveries, %{})
        total_units = max(1, map_size(deliveries))

        ack_count =
          deliveries
          |> Map.values()
          |> Enum.count(&(&1.status == :acknowledged))

        disputed_count =
          deliveries
          |> Map.values()
          |> Enum.count(&(&1.status == :disputed))

        pending_count = total_units - ack_count - disputed_count

        sla_hours = get_in(doc, [:sla_policy, :ack_sla_hours]) || 16
        retention_years = get_in(doc, [:sla_policy, :retention_years]) || 10

        # Оценка времени закрытия кворума с учётом текущих неподтверждённых узлов и споров
        estimated_completion_hours =
          Float.round(pending_count * 3.5 + disputed_count * 8.0, 1)

        sla_headroom_hours = Float.round(sla_hours - estimated_completion_hours, 1)

        sla_breach_risk_pct =
          cond do
            disputed_count > 0 -> 85
            estimated_completion_hours > sla_hours -> 75
            pending_count == 0 -> 0
            true -> round(estimated_completion_hours / max(1, sla_hours) * 50)
          end

        %{
          doc_id: doc.doc_id,
          title: doc.title,
          quorum_status: Map.get(doc, :quorum_status, :pending_quorum),
          acknowledged_units: ack_count,
          disputed_units: disputed_count,
          pending_units: pending_count,
          ack_sla_limit_hours: min(@max_sla_hours, sla_hours),
          estimated_completion_hours: estimated_completion_hours,
          sla_headroom_hours: sla_headroom_hours,
          retention_years: retention_years,
          sla_breach_risk_pct: sla_breach_risk_pct,
          workflow_alert:
            cond do
              disputed_count > 0 -> "COLLISION_ARBITRATION_REQUIRED"
              sla_headroom_hours < 0 -> "CRITICAL_SLA_24H_BREACH_RISK"
              pending_count > 0 -> "AWAITING_PROVINCE_QUORUM"
              true -> "QUORUM_COMPLETED"
            end
        }
      end)

    # Расчёт кумулятивного освоения бюджетов в графе DAG
    dag_budget_utilization =
      broadcasted
      |> Enum.map(fn parent ->
        children =
          Enum.filter(broadcasted, fn d -> d.parent_doc_id == parent.doc_id end)

        spent = Enum.reduce(children, 0, fn c, acc -> acc + c.amount_sesterces end)
        remaining = parent.amount_sesterces - spent

        %{
          parent_doc_id: parent.doc_id,
          parent_limit_hs: parent.amount_sesterces,
          children_count: length(children),
          cumulative_spent_hs: spent,
          remaining_budget_hs: remaining,
          utilization_pct:
            if(parent.amount_sesterces > 0,
              do: Float.round(spent * 100.0 / parent.amount_sesterces, 1),
              else: 0.0
            )
        }
      end)

    %{
      simulated_at: DateTime.utc_now() |> DateTime.to_iso8601(),
      active_documents_count: length(broadcasted),
      workflow_simulations: workflow_metrics,
      dag_budget_ledgers: dag_budget_utilization
    }
  end
end
