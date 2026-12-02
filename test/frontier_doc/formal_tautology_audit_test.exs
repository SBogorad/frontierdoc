defmodule FrontierDoc.Security.FormalTautologyAuditTest do
  use ExUnit.Case, async: false

  alias FrontierDoc.Security.FormalTautologyAudit, as: A

  @bare """
  theorem monotonic_version_strict
      (prevVersion : Nat) :
      prevVersion < prevVersion + 1 := by
    omega
  """

  @projection """
  def MailboxBackpressureValid (depth : Nat) (maxWatermark : Nat) : Prop :=
    maxWatermark ≥ 10 ∧ depth ≤ maxWatermark

  theorem mailbox_backpressure_soundness
      (depth maxWatermark : Nat)
      (h_mbx : MailboxBackpressureValid depth maxWatermark) :
      depth ≤ maxWatermark ∧ maxWatermark ≥ 10 := by
    unfold MailboxBackpressureValid at h_mbx
    omega
  """

  @meaningful """
  theorem real_bound (x : Nat) (h : x > 5) : x ≥ 6 := by
    have h2 : x ≥ 6 := by omega
    exact h2
  """

  test "голая арифметическая тавтология помечается" do
    [f] = A.audit(@bare)
    assert f.theorem == "monotonic_version_strict"
    assert f.reason == :bare_arithmetic_identity
    assert f.suspicious
  end

  test "проекция конъюнктов def в theorem помечается" do
    [f] = A.audit(@projection)
    assert f.theorem == "mailbox_backpressure_soundness"
    assert f.reason == :def_conjunct_projection
  end

  test "theorem с содержательным шагом не помечается" do
    assert A.audit(@meaningful) == []
  end

  test "реальный formal/FrontierDocInvariants.lean содержит находки Першина" do
    source = File.read!("formal/FrontierDocInvariants.lean")
    names = A.audit(source) |> Enum.map(& &1.theorem)

    assert "monotonic_version_strict" in names
    assert "mailbox_backpressure_soundness" in names
    assert "unbriefed_crew_yavka_prohibition_soundness" in names
  end
end
