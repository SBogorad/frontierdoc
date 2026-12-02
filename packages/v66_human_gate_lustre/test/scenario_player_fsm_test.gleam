import frontier_doc/scenario_player_fsm as sp
import gleeunit/should

pub fn three_modes_and_mobile_inline_hint_limit_test() {
  sp.mode_label_ru(sp.AutoDemo) |> should.equal("Авто")
  sp.mode_label_ru(sp.GuidedManual) |> should.equal("С подсказкой")
  sp.mode_label_ru(sp.AiAssisted) |> should.equal("С ИИ")
  sp.is_mobile_width(390) |> should.equal(True)
  sp.is_mobile_width(412) |> should.equal(True)

  let ok_hint =
    sp.InlineHint(
      what_to_do: "Введите сумму 101 при родителе 1000 и активном CIM 900",
      why_rule_fires: "Отменённый cancelled не учитывается, сработает UIC-IRS-30301-CUMULATIVE",
      height_px: 68,
      target_testid: "doc-amount-input",
      uses_popup: False,
    )
  sp.validate_inline_hint(ok_hint) |> should.equal(Ok(Nil))

  let bad_hint = sp.InlineHint(..ok_hint, height_px: 96)
  sp.validate_inline_hint(bad_hint)
  |> should.equal(Error(sp.InvalidMobileHint(96, False)))
}

pub fn ai_assisted_stops_at_human_gate_and_fails_closed_on_unavailable_test() {
  let h =
    sp.InlineHint("Шаг", "Проверка", 64, "sign-btn", False)
  let steps = [
    sp.ScenarioStep("s1", "case_budget_split_cancelled", "amount", h, False),
    sp.ScenarioStep("s2", "case_sign_human_gate", "sign-btn", h, True),
  ]
  let m0 =
    sp.init("sc-budget-split", sp.OrdersAndBudget, 390, steps, sp.GleamRuntime)
    |> sp.update(sp.SwitchMode(sp.AiAssisted))
    |> sp.update(sp.StartScenario)
  m0.status |> should.equal(sp.Running(0))

  let m1 = sp.update(m0, sp.AdvanceStep(sp.StepViolated(["UIC-IRS-30301-CUMULATIVE"])))
  m1.status |> should.equal(sp.AwaitingHumanGate(1))

  let m_fail = sp.update(m1, sp.ConfirmHumanGate(sp.StepUnavailable("ENGINE-UNAVAILABLE")))
  m_fail.status |> should.equal(sp.FinishedFail("ENGINE-UNAVAILABLE"))

  let m_ok = sp.update(m1, sp.ConfirmHumanGate(sp.StepClean))
  m_ok.status |> should.equal(sp.FinishedPass)
}

pub fn ui_layout_four_sections_and_single_human_gate_test() {
  let sections = [
    sp.SectionSummary(sp.DocumentsAndSign, 4, 3),
    sp.SectionSummary(sp.OrdersAndBudget, 3, 2),
    sp.SectionSummary(sp.AiAssistantAndControl, 4, 2),
    sp.SectionSummary(sp.AuditMapAndScenarios, 4, 5),
  ]
  let gate =
    sp.HumanGatePlacement(
      dom_id: "fd-v66-gate",
      section: sp.AiAssistantAndControl,
      instance_count: 1,
      data_level: "2",
      data_gate_fragment: "Лимит 100 000",
      data_override_rate: "12%",
      data_unstructured: "false",
      verdict_source: sp.BeamRuntime,
    )
  sp.validate_ui_layout(sections, gate) |> should.equal(Ok(Nil))
  sp.verdict_source_attr(gate.verdict_source) |> should.equal("beam-runtime")

  let dup_gate = sp.HumanGatePlacement(..gate, instance_count: 2)
  sp.validate_ui_layout(sections, dup_gate)
  |> should.equal(Error(sp.GateNotSingleInstance(2)))
}
