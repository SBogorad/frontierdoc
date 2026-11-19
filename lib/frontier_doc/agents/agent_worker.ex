defmodule FrontierDoc.Agents.AgentWorker do
  @moduledoc """
  Цифровой сотрудник СЭД (GenServer).
  1) Как референт Центра — готовит черновики по текстовому поручению руководителя,
     прогоняя их через предпроверку Gleam (`FrontierGate.precheck_draft/2`) в цикле самоисправления
     под контролем Фронтира №9 (`FrontierGate.verify_agent_autonomy_step/6` — квота токенов и защита от осцилляций).
  2) Как контролёр провинции — слушает события доставки в `FrontierDoc.EventBus` и
     прикрепляет к входящему документу экспертное заключение (`agent_review`).
  """
  use GenServer
  alias FrontierDoc.Pipeline.FrontierGate
  alias FrontierDoc.Dispatch.DocumentActor
  alias FrontierDoc.Agents.LlmClient

  def start_link(config) do
    name = {:via, Registry, {FrontierDoc.AgentRegistry, config.agent_id}}
    GenServer.start_link(__MODULE__, config, name: name)
  end

  @doc """
  Синхронная подготовка и самоисправление черновика цифровым референтом (до 3 попыток через ядро Gleam).
  Возвращает трассу всех шагов предпроверки и итоговый валидный черновик для подписи человеком.
  """
  def draft_with_self_repair(instruction, supervisor_mandate, max_attempts \\ 3) do
    agent_mandate = %{
      mandate_id: "AGENT-" <> supervisor_mandate.mandate_id,
      signer_name: "Цифровой референт (" <> supervisor_mandate.signer_name <> ")",
      role: supervisor_mandate.role,
      home_unit: supervisor_mandate.home_unit,
      actor_kind: {:ai_agent, supervisor_mandate.role, 500_000},
      evectio_valid: true
    }

    do_repair_loop(instruction, agent_mandate, 1, max_attempts, [], [], "")
  end

  defp do_repair_loop(_instruction, _agent_mandate, attempt, max_attempts, last_errors, trace, _prev_fp)
       when attempt > max_attempts do
    {:needs_human, %{attempts: attempt - 1, trace: Enum.reverse(trace), errors: last_errors}}
  end

  defp do_repair_loop(instruction, agent_mandate, attempt, max_attempts, last_errors, trace, prev_fp) do
    candidate_doc =
      if Process.whereis(FrontierDoc.LlmTaskSupervisor) do
        task =
          Task.Supervisor.async_nolink(FrontierDoc.LlmTaskSupervisor, fn ->
            LlmClient.draft_from_instruction(instruction, last_errors)
          end)

        case Task.yield(task, 3_000) || Task.shutdown(task) do
          {:ok, doc} -> doc
          _ -> LlmClient.draft_from_instruction(instruction, last_errors)
        end
      else
        LlmClient.draft_from_instruction(instruction, last_errors)
      end

    current_fp = :erlang.phash2(candidate_doc.payload) |> Integer.to_string()

    case FrontierGate.verify_agent_autonomy_step(
           attempt,
           max_attempts,
           prev_fp,
           current_fp,
           attempt,
           attempt * 1_500
         ) do
      {:quarantine, loop_errs} ->
        {:needs_human,
         %{
           attempts: attempt,
           trace: Enum.reverse(trace),
           errors: loop_errs ++ last_errors
         }}

      :ok ->
        case FrontierGate.precheck_draft(agent_mandate, candidate_doc) do
          {:ok, precheck_receipt} ->
            step_info = %{
              attempt: attempt,
              status: "passed_precheck",
              doc: candidate_doc,
              violations: []
            }

            {:ok,
             %{
               attempts_used: attempt,
               draft: candidate_doc,
               precheck_receipt: precheck_receipt,
               repair_trace: Enum.reverse([step_info | trace])
             }}

          {:quarantine, violations} ->
            step_info = %{
              attempt: attempt,
              status: "repaired_violations",
              doc: candidate_doc,
              violations: violations
            }

            do_repair_loop(
              instruction,
              agent_mandate,
              attempt + 1,
              max_attempts,
              violations,
              [step_info | trace],
              current_fp
            )
        end
    end
  end

  @impl true
  def init(config) do
    if Map.has_key?(config, :unit_code) do
      Registry.register(FrontierDoc.EventBus, {:unit_inbox, config.unit_code}, [])
    end

    {:ok, config}
  end

  @impl true
  def handle_info({:doc_delivered, unit_code, doc_id}, %{unit_code: unit_code} = state) do
    case DocumentActor.get_document_status(DocumentActor, doc_id) do
      nil ->
        :ok

      doc ->
        review = LlmClient.evaluate_for_province(doc, unit_code, Map.get(state, :constraints, %{}))
        DocumentActor.attach_agent_review(DocumentActor, doc_id, unit_code, review)
    end

    {:noreply, state}
  end

  def handle_info(_msg, state), do: {:noreply, state}
end
