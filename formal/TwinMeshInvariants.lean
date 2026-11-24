/-
  FrontierDoc — TwinMeshInvariants.lean (Редакция v55.0.0)

  Отдельный companion-пакет формальной спецификации контура цифровых двойников
  и сотовой автономной синхронизации (RFC #47, документ №48, ADR-005, ADR-006, ADR-007).

  Назначение:
  - зафиксировать 6 инвариантов T-TM-01..T-TM-06 как машинно-проверяемую формальную
    спецификацию модели на чистом Lean 4.9.0 без внешних импортов;
  - НЕ изменять замороженный formal/FrontierDocInvariants.lean
    (32 модуля Слоя I, 109 шифров, 33 theorem, 93/93 мутаций);
  - учитываться в scripts/docs_as_code_sync.py отдельным счётчиком (TwinMesh: 6/6).

  Импорт намеренно опущен: файл собирается в Lean 4.9.0 без Mathlib.
-/

namespace FrontierDoc.Formal.TwinMesh

/-- Гибридные логические часы HLC (физическое время в мс + логический счётчик). -/
structure HlcStamp where
  physicalMs : Nat
  logical : Nat
  deriving DecidableEq, Repr

/-- Строгий лексикографический порядок на метках HLC. -/
def HlcLt (a b : HlcStamp) : Prop :=
  a.physicalMs < b.physicalMs ∨ (a.physicalMs = b.physicalMs ∧ a.logical < b.logical)

/-- Детерминированный шаг продвижения HLC при генерации локального события. -/
def advanceHlc (cur : HlcStamp) (wallMs : Nat) : HlcStamp :=
  if cur.physicalMs < wallMs then
    { physicalMs := wallMs, logical := 0 }
  else
    { physicalMs := cur.physicalMs, logical := cur.logical + 1 }

/-- Операция слияния (join) в полурешётке счётчиков CRDT (G-Counter / LWW-эпоха). -/
def crdtJoin (a b : Nat) : Nat :=
  if a ≤ b then b else a

/-- Источник изменения состояния цифрового двойника (ADR-006: Sensor Truth vs Legal Truth). -/
inductive TruthSource where
  | sensorTelemetry : TruthSource
  | aiAgent : TruthSource
  | humanMandate : TruthSource
  deriving DecidableEq, Repr

/-- Состояние цифрового двойника: раздельные слои телеметрии и юридической истины. -/
structure TwinState where
  sensorValue : Nat
  legalStatus : Nat
  deriving DecidableEq, Repr

/-- Применение пакета телеметрии: обновляет только sensorValue, оставляя legalStatus неприкосновенным. -/
def applySensorTelemetry (st : TwinState) (newSensorValue : Nat) : TwinState :=
  { sensorValue := newSensorValue, legalStatus := st.legalStatus }

/-- Предикат допустимости изменения юридического статуса (Legal Truth). -/
def LegalTruthTransitionAllowed (src : TruthSource) (mandateValid : Bool) : Prop :=
  src = .humanMandate ∧ mandateValid = true

/-- Предикат допустимости необратимой финансовой/юридической проводки в сотовом режиме (ADR-005). -/
def IrreversibleCommitAllowed (dcConnected : Bool) (quorumSigned : Bool) : Prop :=
  dcConnected = true ∧ quorumSigned = true

/- ===========================================================================
   6 ТЕОРЕМ КОНТУРА TWIN-MESH (T-TM-01 .. T-TM-06)
   =========================================================================== -/

/- T-TM-01: монотонность HLC — каждое локальное событие строго увеличивает метку HLC. -/
theorem hlc_monotonicity_under_advance (cur : HlcStamp) (wallMs : Nat) :
    HlcLt cur (advanceHlc cur wallMs) := by
  unfold HlcLt advanceHlc
  by_cases h : cur.physicalMs < wallMs
  · rw [if_pos h]
    exact Or.inl h
  · rw [if_neg h]
    exact Or.inr ⟨rfl, Nat.lt_succ_self cur.logical⟩

/- T-TM-02: законы полурешётки CRDT (коммутативность и идемпотентность операции join). -/
theorem crdt_join_commutative_and_idempotent (a b : Nat) :
    crdtJoin a b = crdtJoin b a ∧ crdtJoin a a = a := by
  unfold crdtJoin
  refine ⟨?_, ?_⟩
  · by_cases h1 : a ≤ b
    · by_cases h2 : b ≤ a
      · rw [if_pos h1, if_pos h2]
        omega
      · rw [if_pos h1, if_neg h2]
    · by_cases h2 : b ≤ a
      · rw [if_neg h1, if_pos h2]
      · omega
  · rw [if_pos (Nat.le_refl a)]

/- T-TM-03 (ADR-006): телеметрия датчика (Sensor Truth) никогда не перезаписывает Legal Truth. -/
theorem sensor_truth_never_overwrites_legal_truth (st : TwinState) (newVal : Nat) :
    (applySensorTelemetry st newVal).legalStatus = st.legalStatus := by
  unfold applySensorTelemetry
  rfl

/- T-TM-04 (ADR-006): датчик и ИИ-агент никогда не могут изменить юридический статус (Legal Truth). -/
theorem sensor_and_ai_cannot_mutate_legal_truth (mandateValid : Bool) :
    (¬ LegalTruthTransitionAllowed .sensorTelemetry mandateValid) ∧
    (¬ LegalTruthTransitionAllowed .aiAgent mandateValid) := by
  refine ⟨?_, ?_⟩
  · intro h
    unfold LegalTruthTransitionAllowed at h
    cases h.1
  · intro h
    unfold LegalTruthTransitionAllowed at h
    cases h.1

/- T-TM-05 (ADR-005, Zero-DC AP safety boundary): при потере связи с ЦОД (dcConnected = false)
   необратимая проводка жёстко запрещена независимо от локальных подписей. -/
theorem zero_dc_ap_mode_forbids_irreversible_commit (quorumSigned : Bool) :
    ¬ IrreversibleCommitAllowed false quorumSigned := by
  intro h
  unfold IrreversibleCommitAllowed at h
  cases h.1

/- T-TM-06: связный инвариант безопасности контура TwinMesh. -/
theorem twin_mesh_safety_soundness (cur : HlcStamp) (wallMs : Nat) (st : TwinState) (newVal : Nat) :
    HlcLt cur (advanceHlc cur wallMs) ∧
    (applySensorTelemetry st newVal).legalStatus = st.legalStatus ∧
    (∀ m, ¬ LegalTruthTransitionAllowed .sensorTelemetry m) ∧
    (∀ m, ¬ LegalTruthTransitionAllowed .aiAgent m) ∧
    (∀ q, ¬ IrreversibleCommitAllowed false q) := by
  exact ⟨
    hlc_monotonicity_under_advance cur wallMs,
    sensor_truth_never_overwrites_legal_truth st newVal,
    fun m => (sensor_and_ai_cannot_mutate_legal_truth m).1,
    fun m => (sensor_and_ai_cannot_mutate_legal_truth m).2,
    zero_dc_ap_mode_forbids_irreversible_commit
  ⟩

end FrontierDoc.Formal.TwinMesh
