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

  # v66.2.3 (акт Эгиды №665): две полноценные двусторонние теоремы Шага B
  # ложно помечались эвристикой :def_conjunct_projection.
  @version_transition """
  theorem version_transition_strict_and_rejects_stale
      (d : VersionedDoc) (proposed : Nat) :
      (∀ d', publishRevision d proposed = some d' → d.version < d'.version) ∧
      (proposed ≤ d.version → publishRevision d proposed = none) := by
    constructor
    · intro d' h
      unfold publishRevision at h
      split at h
      · rename_i hgt
        injection h with heq
        subst heq
        exact hgt
      · contradiction
    · intro hle
      unfold publishRevision
      split
      · rename_i hgt
        omega
      · rfl
  """

  @mailbox_admit """
  theorem mailbox_admit_preserves_bound_and_rejects_full
      (st : MailboxState) :
      (∀ st', admitMessage st = some st' → st'.depth ≤ st'.maxWatermark) ∧
      (st.depth ≥ st.maxWatermark → admitMessage st = none) := by
    constructor
    · intro st' h
      unfold admitMessage at h
      split at h
      · rename_i hcond
        injection h with heq
        subst heq
        omega
      · contradiction
    · intro h_full
      unfold admitMessage
      split
      · rename_i hcond
        omega
      · rfl
  """

  test "v66.2.3: двусторонние теоремы перехода НЕ помечаются (ложное срабатывание №665)" do
    assert A.audit(@version_transition) == []
    assert A.audit(@mailbox_admit) == []
  end

  test "v66.2.3: настоящая проекция def по-прежнему помечается" do
    [f] = A.audit(@projection)
    assert f.reason == :def_conjunct_projection
  end
end
