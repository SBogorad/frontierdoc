defmodule FrontierDoc.EASD.EasdWorkflowEngine do
  @moduledoc """
  Движок делопроизводства и документирования управленческой деятельности по стандартам
  **Открытая СЭД Корпорация «Синтез»** (Типовой регламент СЭД (ГОСТ Р 7.0.97-2016), Регламент оперативного согласования SLA, модуль «Рабочее место руководителя» РМР
  и ГОСТ Р 7.0.97-2016).
  Управляет структурой папок Открытая СЭД (`Входящие`, `Исходящие`, `Внутренние ОРД`, `Проекты`, `На согласовании`,
  `На подпись в РМР`, `Поручения и резолюции`, `Договорная работа`), редактором текста документа,
  листом согласования и контролем исполнения поручений.
  Сквозным образом вызывает Фронтир #18 (`easd_workflow_frontier.gleam`) через `FrontierGate`.
  """

  alias FrontierDoc.Pipeline.FrontierGate

  @doc "Верифицирует Регистрационную Карточку (РК) Открытая СЭД, Лист согласования и закрытие контрольного поручения"
  def evaluate_easd_workflow(params \\ %{}) do
    rk_number = Map.get(params, :rk_number, "РК-РАСП-2026-SLA-ORD")
    body_chars = Map.get(params, :body_text_chars, 420)
    min_chars = Map.get(params, :min_body_chars, 40)
    addressees = Map.get(params, :addressees_count, 3)
    revision = Map.get(params, :editor_revision, 2)

    collected_visas = Map.get(params, :collected_visas_count, 4)
    required_visas = Map.get(params, :required_visas_count, 4)
    unresolved_remarks = Map.get(params, :unresolved_remarks_count, 0)

    instruction_id = Map.get(params, :instruction_id, "ПОРУЧ-Открытая СЭД-709-1")
    has_executor = Map.get(params, :has_responsible_executor, true)
    deadline_h = Map.get(params, :deadline_hours, 24)
    report_chars = Map.get(params, :execution_report_chars, 85)

    gate_res =
      FrontierGate.verify_easd_workflow_gate(
        rk_number,
        body_chars,
        min_chars,
        addressees,
        revision,
        collected_visas,
        required_visas,
        unresolved_remarks,
        instruction_id,
        has_executor,
        deadline_h,
        report_chars
      )

    %{
      registration_card: %{
        rk_number: rk_number,
        body_text_chars: body_chars,
        min_body_chars: min_chars,
        addressees_count: addressees,
        editor_revision: revision
      },
      approval_sheet: %{
        collected_visas_count: collected_visas,
        required_visas_count: required_visas,
        unresolved_remarks_count: unresolved_remarks,
        ready_for_rmr_signature: collected_visas >= required_visas and unresolved_remarks == 0
      },
      resolution_control: %{
        instruction_id: instruction_id,
        has_responsible_executor: has_executor,
        deadline_hours: deadline_h,
        execution_report_chars: report_chars
      },
      easd_folders: [
        "inbox",
        "outgoing",
        "internal_ord",
        "drafts_editor",
        "on_approval",
        "for_signature_rmr",
        "resolutions_control",
        "contracts_upd",
        "quarantine"
      ],
      frontier_18_status: gate_res
    }
  end
end
