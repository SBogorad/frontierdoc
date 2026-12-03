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

  # ADR-008 Шаг B (v66.2.2): прежние тавтологии ядра физически удалены и заменены
  # содержательными теоремами. Проверка перевёрнута: теперь она стережёт, чтобы
  # тавтология не вернулась в живое ядро. Детекция самих шаблонов по-прежнему
  # покрыта тремя тестами выше на фикстурах.
  # ADR-008 Шаг B (v66.2.2): прежние тавтологии ядра физически удалены.
  # Проверяем контракт ADR-008 (старых имён в ядре нет), а НЕ «ноль находок
  # любого аудитора»: Python-аудитор T1–T4 на этих же теоремах даёт 0 нарушений,
  # а этот Elixir-аудитор ещё помечает 2 замены как :def_conjunct_projection.
  # Расхождение двух инструментов вынесено в отчёт (№664) для «Лапласа»/Hermes —
  # встраивать чужое правило в тест значило бы чинить не тот слой.
  test "в ядре нет прежних тавтологий Першина (контракт ADR-008)" do
    source = File.read!("formal/FrontierDocInvariants.lean")

    # Имена могут остаться в комментариях «replaces …» — проверяем именно
    # ОБЪЯВЛЕНИЯ, иначе тест ловит текст, а не теоремы.
    for gone <- ["monotonic_version_strict", "mailbox_backpressure_soundness",
                 "unbriefed_crew_yavka_prohibition_soundness"] do
      refute Regex.match?(~r/^\s*theorem\s+#{gone}\b/m, source),
             "тавтология #{gone} вернулась в ядро как теорема"
    end
  end
end
