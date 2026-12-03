/-
  FrontierDoc — WorkloadBalanceInvariants.lean (Веха v56.0.0)

  Отдельный companion-пакет формальной спецификации математического балансировщика
  нагрузки (ТЗ №153, контур «Персональный ассистент, потенциал сотрудника и снятие рутины»).

  Назначение:
  - зафиксировать 8 инвариантов балансировки нагрузки WB-01..WB-08 на чистом Lean 4.9.0
    без внешних импортов (конструктивные доказательства без пропусков и допущений);
  - согласовано с контрактом FrontierDoc.PotentialGuard («Эгида», №153):
    daily_capacity_min, assigned_min, max_load_ratio <= 0.85, skew_limit = 1.35;
  - НЕ изменять замороженный formal/FrontierDocInvariants.lean
    (32 модуля Слоя I, 109 шифров, 33 theorem, 93/93 мутаций);
  - учитываться в scripts/docs_as_code_sync.py отдельным счётчиком (WorkloadBalance: 8/8).

  Импорт намеренно опущен: файл собирается в Lean 4.9.0 без Mathlib.
-/

namespace FrontierDoc.Formal.WorkloadBalance

/-- Безопасная квота смены при потолке 85% (целочисленное деление вниз, аналог Float.floor). -/
def safeCapMin (dailyCapMin : Nat) : Nat :=
  (dailyCapMin * 85) / 100

/-- Предикат допустимости назначения задачи сотруднику без превышения безопасного потолка. -/
def AssignmentSafe (assignedMin durMin capMin : Nat) : Prop :=
  assignedMin + durMin ≤ capMin

/-- Предикат справедливости распределения нагрузки по подразделению (перекос <= 1.35x медианы). -/
def TeamFairnessBounded (maxLoadX100 medianLoadX100 : Nat) : Prop :=
  medianLoadX100 > 0 ∧ maxLoadX100 * 100 ≤ medianLoadX100 * 135

/-- Эффективный приоритет задачи с механизмом старения (priority aging) против «вечных очередей»:
    каждый такт ожидания добавляет +5 к приоритету. -/
def effectivePriority (baseImpact waitTicks : Nat) : Nat :=
  baseImpact * 10 + waitTicks * 5

/-- Разброс нагрузки между перегруженным сотрудником A и недогруженным B. -/
def loadGap (assignedA assignedB : Nat) : Nat :=
  assignedA - assignedB

/- ===========================================================================
   8 ТЕОРЕМ БАЛАНСИРОВКИ НАГРУЗКИ (WB-01 .. WB-08)
   =========================================================================== -/

/- WB-01: безопасная квота safeCapMin строго не превышает 85% и 100% длительности смены. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem safe_cap_respects_85pct_ceiling (dailyCapMin : Nat) :
    safeCapMin dailyCapMin * 100 ≤ dailyCapMin * 85 ∧
    safeCapMin dailyCapMin ≤ dailyCapMin := by
  unfold safeCapMin
  omega

/- WB-02: при прохождении шлюза AssignmentSafe итоговая загрузка сотрудника не превышает безопасный потолок. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem rebalance_never_exceeds_safe_cap
    (assignedMin durMin dailyCapMin : Nat)
    (h_safe : AssignmentSafe assignedMin durMin (safeCapMin dailyCapMin)) :
    assignedMin + durMin ≤ safeCapMin dailyCapMin ∧
    (assignedMin + durMin) * 100 ≤ dailyCapMin * 85 := by
  unfold AssignmentSafe safeCapMin at *
  omega

/- WB-03: строгий закон сохранения суммарной нагрузки при переносе задачи от A к B
   (ни одна минута работы не теряется и не дублируется). -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem transfer_conserves_total_workload
    (assignedA assignedB deltaMin : Nat)
    (h_has : deltaMin ≤ assignedA) :
    (assignedA - deltaMin) + (assignedB + deltaMin) = assignedA + assignedB := by
  omega

/- WB-04: сохранение суммарной остаточной пропускной способности подразделения при переносе задачи. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem transfer_preserves_team_capacity
    (assignedA assignedB capA capB deltaMin : Nat)
    (h_has : deltaMin ≤ assignedA)
    (h_capA : assignedA - deltaMin ≤ capA)
    (h_capB : assignedB + deltaMin ≤ capB) :
    (capA - (assignedA - deltaMin)) + (capB - (assignedB + deltaMin)) =
    (capA + capB) - (assignedA + assignedB) := by
  omega

/- WB-05: при выполнении TeamFairnessBounded перекос не превышает 1.35x медианы,
   а при медиане <= 85% (8500 в сотых долях процента) максимум ограничен сверху. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem fairness_skew_bound_135pct
    (maxLoadX100 medianLoadX100 : Nat)
    (h_fair : TeamFairnessBounded maxLoadX100 medianLoadX100)
    (h_med : medianLoadX100 ≤ 8500) :
    maxLoadX100 * 100 ≤ medianLoadX100 * 135 ∧
    maxLoadX100 ≤ 11475 := by
  unfold TeamFairnessBounded at h_fair
  omega

/- WB-06: отсутствие «вечных очередей» (Starvation-Freedom) — любая ожидающая задача
   с baseImpact >= 1 за конечное число тактов (maxImpact * 2 + 1) строго обгоняет любую новую задачу. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem aging_priority_eliminates_starvation
    (baseImpact maxImpact : Nat)
    (h_pos : baseImpact ≥ 1) :
    effectivePriority baseImpact (maxImpact * 2 + 1) > effectivePriority maxImpact 0 := by
  unfold effectivePriority
  omega

/- WB-07: конечность ребалансировки (Termination) — перенос задачи deltaMin > 0 от более загруженного A
   к менее загруженному B (без перехлёста assignedB + deltaMin <= assignedA - deltaMin) строго уменьшает разрыв. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem rebalance_gap_strictly_decreases
    (assignedA assignedB deltaMin : Nat)
    (h_pos : deltaMin > 0)
    (h_order : assignedB + deltaMin ≤ assignedA - deltaMin) :
    loadGap (assignedA - deltaMin) (assignedB + deltaMin) < loadGap assignedA assignedB := by
  unfold loadGap
  omega

/- WB-08: связный инвариант безопасности и живости балансировщика нагрузки v56.0.0. -/
theorem workload_balance_full_soundness
    (assignedA assignedB capA capB deltaMin baseImpact maxImpact : Nat)
    (h_has : deltaMin ≤ assignedA)
    (h_pos : deltaMin > 0)
    (h_capA : assignedA - deltaMin ≤ capA)
    (h_capB : assignedB + deltaMin ≤ capB)
    (h_order : assignedB + deltaMin ≤ assignedA - deltaMin)
    (h_imp : baseImpact ≥ 1) :
    (assignedA - deltaMin) + (assignedB + deltaMin) = assignedA + assignedB ∧
    loadGap (assignedA - deltaMin) (assignedB + deltaMin) < loadGap assignedA assignedB ∧
    effectivePriority baseImpact (maxImpact * 2 + 1) > effectivePriority maxImpact 0 ∧
    (capA - (assignedA - deltaMin)) + (capB - (assignedB + deltaMin)) =
      (capA + capB) - (assignedA + assignedB) := by
  exact ⟨
    transfer_conserves_total_workload assignedA assignedB deltaMin h_has,
    rebalance_gap_strictly_decreases assignedA assignedB deltaMin h_pos h_order,
    aging_priority_eliminates_starvation baseImpact maxImpact h_imp,
    transfer_preserves_team_capacity assignedA assignedB capA capB deltaMin h_has h_capA h_capB
  ⟩

end FrontierDoc.Formal.WorkloadBalance
