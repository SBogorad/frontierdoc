defmodule FrontierDoc.BPMS.BpmnActorEngine do
  @moduledoc """
  Акторный движок исполнимых бизнес-процессов BPMN 2.0 на базе Erlang/OTP (BEAM) и Gleam.
  Каждому экземпляру бизнес-процесса соответствует изолированный легковесный процесс BEAM (~2,4 КБ RAM),
  а статистика прохождения шагов и узких мест (Camunda-style Process Heatmap) агрегируется в памяти `:ets`
  за микросекунды без нагрузки на дисковую СУБД.
  Интегрирован с Фронтиром №13 (`bpmn_annuity_frontier.gleam`) через `FrontierGate.verify_bpmn_and_annuity/8`.
  """
  alias FrontierDoc.Pipeline.FrontierGate

  @heatmap_table :frontier_bpmn_heatmap_ets

  @doc "Инициализирует неблокирующую таблицу :ets для тепловой карты шагов BPMN 2.0"
  def init_heatmap_ets do
    case :ets.whereis(@heatmap_table) do
      :undefined ->
        :ets.new(@heatmap_table, [:named_table, :public, :set, {:read_concurrency, true}, {:write_concurrency, true}])

      _tid ->
        @heatmap_table
    end
  end

  @doc "Фиксирует прохождение токена бизнес-процесса через узел BPMN 2.0 и обновляет тепловую карту в :ets"
  def record_step_transition(node_id, duration_ms) when is_binary(node_id) and is_integer(duration_ms) do
    init_heatmap_ets()
    :ets.update_counter(@heatmap_table, {node_id, :instances}, {2, 1}, {{node_id, :instances}, 0})
    :ets.update_counter(@heatmap_table, {node_id, :total_ms}, {2, max(duration_ms, 0)}, {{node_id, :total_ms}, 0})
    :ok
  end

  @doc "Возвращает снимок тепловой карты процесса (Camunda-style Heatmap), расчёт аннуитета (слайд 8) и вердикт Фронтира #13 Gleam"
  def compute_annuity_and_transferred_effect(
        annual_effect_c,
        discount_rate_k,
        years_t,
        fallback_reserve,
        gateway_id \\ "GW-DISPATCH-XOR-1",
        branches \\ 2,
        unhandled_timeouts \\ 0
      ) do
    perpetuity_pv = annual_effect_c / discount_rate_k
    discount_factor = :math.pow(1.0 + discount_rate_k, years_t)
    perpetuity_error = perpetuity_pv / discount_factor
    annuity_pv = perpetuity_pv - perpetuity_error
    error_pct = round(perpetuity_error / perpetuity_pv * 100.0)

    gleam_verdict =
      case FrontierGate.verify_bpmn_and_annuity(
             gateway_id,
             branches,
             unhandled_timeouts,
             years_t,
             error_pct,
             60,
             round(annual_effect_c),
             round(fallback_reserve)
           ) do
        :ok -> %{status: "verified_ok", violations: []}
        {:quarantine, errs} -> %{status: "quarantined", violations: errs}
      end

    %{
      gateway_id: gateway_id,
      annual_effect_c: annual_effect_c,
      discount_rate_k: discount_rate_k,
      lifecycle_years_t: years_t,
      perpetuity_pv: Float.round(perpetuity_pv, 2),
      annuity_pv: Float.round(annuity_pv, 2),
      perpetuity_error_delta: Float.round(perpetuity_error, 2),
      perpetuity_error_pct: error_pct,
      transferred_effect_shielded: fallback_reserve >= annual_effect_c,
      gleam_frontier_13_verdict: gleam_verdict
    }
  end
end
