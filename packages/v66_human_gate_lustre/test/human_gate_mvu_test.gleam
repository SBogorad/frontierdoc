import frontier_doc/human_gate_mvu as hg
import gleam/option.{None, Some}
import gleeunit/should

pub fn high_risk_cognitive_forcing_blocks_fast_rubber_stamping_test() {
  let m0 =
    hg.init(
      "doc-hr-1",
      hg.Rule,
      hg.Level2DraftHumanGate,
      hg.HumanMchd003,
      True,
      False,
      [hg.SpanProvenance("amount", "100000", "Лимит 100 000 руб.", "abc123")],
    )

  // Сразу одобрить нельзя — прошло 0 сек из 15
  let m1 = hg.update(m0, hg.AttemptApprove)
  m1.decision |> should.equal(hg.PendingReview)
  m1.last_block |> should.equal(Some(hg.ReviewTooFast(0, 15)))

  // Прошло 15 сек, но критическая цифра не подтверждена
  let m2 = m1 |> hg.update(hg.TickReviewSecond(15)) |> hg.update(hg.AttemptApprove)
  m2.last_block |> should.equal(Some(hg.CriticalFigureNotConfirmed))

  // После явного подтверждения цифры одобрение проходит
  let m3 = m2 |> hg.update(hg.ConfirmCriticalFigure) |> hg.update(hg.AttemptApprove)
  m3.decision |> should.equal(hg.ApprovedByHuman)
  m3.last_block |> should.equal(None)
}

pub fn agent_cannot_approve_and_informal_escalates_to_record_test() {
  let agent_m =
    hg.init("doc-2", hg.Record, hg.Level2DraftHumanGate, hg.AiAgent, False, False, [])
  let a1 = hg.update(agent_m, hg.AttemptApprove)
  a1.last_block |> should.equal(Some(hg.SignatoryNotHuman))

  let inf_m =
    hg.init("doc-3", hg.Informal, hg.Level2DraftHumanGate, hg.HumanMchd003, False, False, [])
  let i1 = hg.update(inf_m, hg.AttemptApprove)
  i1.last_block |> should.equal(Some(hg.InformalClassNotIssuable))

  let i2 = hg.update(i1, hg.EscalateInformalToRecord)
  i2.entity_class |> should.equal(hg.Record)
  i2.decision |> should.equal(hg.EscalatedToRecord)
}

pub fn rubber_stamping_warning_triggers_after_five_zero_override_approvals_test() {
  let m0 =
    hg.init("doc-4", hg.Record, hg.Level2DraftHumanGate, hg.HumanMchd003, False, False, [])
  let m5 =
    m0
    |> hg.update(hg.AttemptApprove)
    |> hg.update(hg.AttemptApprove)
    |> hg.update(hg.AttemptApprove)
    |> hg.update(hg.AttemptApprove)
    |> hg.update(hg.AttemptApprove)
  m5.telemetry.total_decisions |> should.equal(5)
  m5.telemetry.human_overrides |> should.equal(0)
  m5.telemetry.rubber_stamping_warning |> should.equal(True)

  // После хотя бы одной правки человека предупреждение снимается
  let m6 = hg.update(m5, hg.RejectWithOverride("Неверная дата"))
  m6.telemetry.human_overrides |> should.equal(1)
  m6.telemetry.rubber_stamping_warning |> should.equal(False)
}
