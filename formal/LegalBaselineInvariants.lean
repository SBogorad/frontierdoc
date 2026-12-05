/-
  FrontierDoc — LegalBaselineInvariants.lean (Редакция v55.0.0)

  Отдельный companion-пакет формальной правовой базы для горизонта v55.0.0.

  Назначение:
  - зафиксировать правовую оговорку как машинно-проверяемую формальную спецификацию
    инвариантов модели (с закрытием замечаний «Лапласа» №105 и гетерогенного ревью
    «Эгиды» №106: E-LB-1..E-LB-4 и LB-10);
  - НЕ заменять юридический текст, экспертное заключение, утверждённую методику,
    сертифицированные СКЗИ и парные негативные security-тесты в Plug Auth / Контуре F;
  - НЕ изменять замороженный formal/FrontierDocInvariants.lean
    (32 модуля Слоя I, 109 шифров, 33 theorem, 93/93 мутаций).

  Правовая оговорка:
  ИИ-агент не является субъектом права. Подписание и принятие юридически значимого
  решения остаются за человеком — владельцем активной и неотозванной МЧД 003.
  Отношение NormOverrides ниже выражает модельный частичный порядок внутри СЭД
  (63-ФЗ и 152-ФЗ приоритетнее eIDAS-фрейминга и применяются совместно), а не
  юридическое заключение.

  Импорт намеренно опущен: базовый FrontierDocInvariants.lean тоже собирается в Lean 4.9+
  без внешних зависимостей.
-/

namespace FrontierDoc.Formal.LegalBaseline

/-- Субъекты модели: человек и ИИ-агент. -/
inductive LegalActor where
  | human : LegalActor
  | aiAgent : LegalActor
  deriving DecidableEq, Repr

/-- Типы событий жизненного цикла резолюции по Контуру F. -/
inductive ResolutionEventKind where
  | recommendationDrafted : ResolutionEventKind
  | resolutionSigned : ResolutionEventKind
  | resolutionClosed : ResolutionEventKind
  deriving DecidableEq, Repr

/-- Нормативные контуры модели (без арифметической нумерации «закон как число», Q-02). -/
inductive NormOrder where
  | eidas : NormOrder
  | rf63 : NormOrder
  | rf152 : NormOrder
  deriving DecidableEq, Repr

/-- Чистый частичный порядок модельного приоритета норм (Q-02):
    63-ФЗ и 152-ФЗ приоритетнее eIDAS-фрейминга и несравнимы между собой (применяются совместно). -/
inductive NormOverrides : NormOrder → NormOrder → Prop where
  | rf63OverEidas : NormOverrides .rf63 .eidas
  | rf152OverEidas : NormOverrides .rf152 .eidas

/-- Доказательный тип статуса МЧД 003 вместо сырого Bool от вызывающего (Q-04):
    unverifiedClaim — неподтверждённое заявление клиента;
    cprrVerified — подтверждение из ЦПРР ФНС с отметкой времени, TTL > 0 и валидной подписью. -/
inductive MchdEvidence where
  | unverifiedClaim : MchdEvidence
  | cprrVerified (checkedAtUtc : Nat) (ttlSec : Nat) (sigOk : Bool) : MchdEvidence
  deriving DecidableEq, Repr

/-- Предикат валидности свидетельства МЧД 003. -/
def MchdEvidenceValid : MchdEvidence → Prop
  | .unverifiedClaim => False
  | .cprrVerified _ ttlSec sigOk => ttlSec > 0 ∧ sigOk = true

/-- Доказательный тип подтверждения закрытия владельцем продукта (E-LB-3, синхронизировано с №89). -/
inductive HumanOwnerAcceptance where
  | missing : HumanOwnerAcceptance
  | signedByHumanOwner (ownerSigPresent : Bool) (detachedAttestationOk : Bool) : HumanOwnerAcceptance
  deriving DecidableEq, Repr

/-- Предикат верифицированного подтверждения человеком (accepted_by_human_owner). -/
def HumanOwnerAccepted : HumanOwnerAcceptance → Prop
  | .missing => False
  | .signedByHumanOwner ownerSigPresent detachedAttestationOk =>
      ownerSigPresent = true ∧ detachedAttestationOk = true

/-- Подпись разрешена только человеку с подтверждённой валидной и неотозванной МЧД 003. -/
def SignatureAllowed (actor : LegalActor) (ev : MchdEvidence) (mchdRevoked : Bool) : Prop :=
  actor = .human ∧ MchdEvidenceValid ev ∧ mchdRevoked = false

/-- ИИ-агент может породить только черновик рекомендации. -/
def AiMayEmit (kind : ResolutionEventKind) : Prop :=
  kind = .recommendationDrafted

/-- Юридический эффект возникает только при человеческой подписи и событии подписания. -/
def LegalEffectAllowed (actor : LegalActor) (kind : ResolutionEventKind)
    (ev : MchdEvidence) (mchdRevoked : Bool) : Prop :=
  SignatureAllowed actor ev mchdRevoked ∧ kind = .resolutionSigned

/-- Закрытие резолюции (RESOLUTION_CLOSED) разрешено только человеку с валидной неотозванной МЧД 003
    и при наличии верифицированного подтверждения владельца (E-LB-3). -/
def ClosureAllowed (actor : LegalActor) (kind : ResolutionEventKind)
    (ev : MchdEvidence) (mchdRevoked : Bool) (acc : HumanOwnerAcceptance) : Prop :=
  SignatureAllowed actor ev mchdRevoked ∧
  kind = .resolutionClosed ∧
  HumanOwnerAccepted acc

/-- Контур 152-ФЗ: открытые ПДн не попадают в неизменяемую цепочку, используется pii_token. -/
def PiiContourValid (rawPiiInMerkle : Bool) (piiTokenUsed : Bool) : Prop :=
  rawPiiInMerkle = false ∧ piiTokenUsed = true

/-- Состояние внешнего хранилища персональных данных edms_pii_vault (ст. 21 152-ФЗ). -/
structure PiiVaultState where
  vaultEpochId : Nat
  activePiiRecords : Nat
  deriving DecidableEq, Repr

/-- Запись неизменяемого журнала Меркла (E-LB-1): хранит только хеш токена ПДн и эпоху хранилища. -/
structure LedgerEntry where
  entryId : Nat
  piiTokenHash : Nat
  vaultEpochId : Nat
  merkleRoot : Nat
  rawPiiInMerkle : Bool
  piiTokenUsed : Bool
  deriving DecidableEq, Repr

/-- Канонический конструктор санитизированной записи журнала Меркла (E-LB-1). -/
def mkSanitizedLedgerEntry (entryId piiTokenHash vaultEpochId merkleRoot : Nat) : LedgerEntry :=
  { entryId := entryId
    piiTokenHash := piiTokenHash
    vaultEpochId := vaultEpochId
    merkleRoot := merkleRoot
    rawPiiInMerkle := false
    piiTokenUsed := true }

/-- Связное состояние «неизменяемая запись Меркла + внешнее хранилище ПДн». -/
structure LedgerWithVault where
  entry : LedgerEntry
  vault : PiiVaultState
  deriving DecidableEq, Repr

/-- Криптошредирование по ст. 21 152-ФЗ: удаление ПДн из edms_pii_vault и смена эпохи ключа
    без модификации неизменяемой записи Меркла. -/
def shredPiiVault (state : LedgerWithVault) : LedgerWithVault :=
  { entry := state.entry
    vault := { vaultEpochId := state.vault.vaultEpochId + 1, activePiiRecords := 0 } }

/- ===========================================================================
   ТЕОРЕМЫ ПРАВОВОЙ БАЗЫ (LB-01 .. LB-10, с дополнениями E-LB-1..E-LB-4)
   =========================================================================== -/

/- LB-01: положительный путь — человек с подтверждённой ЦПРР ФНС и неотозванной МЧД 003 вправе подписать.
   В v66.3.0 свидетель подставлен термом прямо в `legal_baseline_soundness`:
   отдельной теоремой он был бы тавтологией (T1) и накручивал бы счётчик теорем. -/
/- LB-01 (положительный путь): человек с подтверждённой ЦПРР ФНС и неотозванной МЧД 003 вправе подписать.
   Теорема удалена в 23a8911 (ADR-008 Шаг B, «компаньоны») вместе с 4 соседними, но ссылка
   в `legal_baseline_soundness` и векторы PC-13..PC-26 корпуса паритета остались —
   из-за этого `lake build LegalBaselineInvariants` падал с «unknown identifier»
   с v66.2.2 по v66.3.0 (найдено при сборке релиза v66.3.0). -/
theorem human_owner_of_mchd003_may_sign (checkedAtUtc ttlSec : Nat) (h_ttl : ttlSec > 0) :
    SignatureAllowed .human (.cprrVerified checkedAtUtc ttlSec true) false := by
  have h_valid : MchdEvidenceValid (.cprrVerified checkedAtUtc ttlSec true) := ⟨h_ttl, rfl⟩
  exact ⟨rfl, h_valid, rfl⟩

theorem ai_agent_is_not_a_signatory (ev : MchdEvidence) (mchdRevoked : Bool) :
    ¬ SignatureAllowed .aiAgent ev mchdRevoked := by
  intro h
  unfold SignatureAllowed at h
  cases h.1

/- LB-02b (E-LB-2): отозванная МЧД (mchdRevoked = true) запрещает подпись любому субъекту, включая человека. -/
theorem revoked_mchd_forbids_signature (actor : LegalActor) (ev : MchdEvidence) :
    ¬ SignatureAllowed actor ev true := by
  intro h
  unfold SignatureAllowed at h
  cases h.2.2

/- LB-02c (E-LB-2, Q-04): неподтверждённое заявление клиента (.unverifiedClaim) запрещает подпись любому субъекту. -/
theorem unverified_mchd_forbids_signature (actor : LegalActor) (mchdRevoked : Bool) :
    ¬ SignatureAllowed actor .unverifiedClaim mchdRevoked := by
  intro h
  unfold SignatureAllowed MchdEvidenceValid at h
  exact h.2.1

/- LB-02d (E-LB-2, Q-04): любое невалидное свидетельство МЧД (например, ttlSec = 0 или sigOk = false) запрещает подпись. -/
theorem invalid_mchd_evidence_forbids_signature
    (actor : LegalActor) (ev : MchdEvidence) (mchdRevoked : Bool)
    (h_invalid : ¬ MchdEvidenceValid ev) :
    ¬ SignatureAllowed actor ev mchdRevoked := by
  intro h
  unfold SignatureAllowed at h
  exact h_invalid h.2.1

/- LB-03: ИИ-агент не порождает событие RESOLUTION_SIGNED. -/
theorem ai_cannot_emit_signed_resolution :
    ¬ AiMayEmit .resolutionSigned := by
  intro h
  unfold AiMayEmit at h
  cases h

/- LB-04: ИИ-агент не закрывает резолюцию. -/
theorem ai_cannot_close_resolution :
    ¬ AiMayEmit .resolutionClosed := by
  intro h
  unfold AiMayEmit at h
  cases h

/- LB-05: юридический эффект может создать только человек. -/
theorem missing_human_acceptance_forbids_closure
    (actor : LegalActor) (kind : ResolutionEventKind)
    (ev : MchdEvidence) (mchdRevoked : Bool) :
    ¬ ClosureAllowed actor kind ev mchdRevoked .missing := by
  intro h
  unfold ClosureAllowed HumanOwnerAccepted at h
  exact h.2.2

/- LB-06: ИИ-агент никогда не создаёт юридический эффект. -/
theorem ai_agent_never_produces_legal_effect
    (kind : ResolutionEventKind) (ev : MchdEvidence) (mchdRevoked : Bool) :
    ¬ LegalEffectAllowed .aiAgent kind ev mchdRevoked := by
  intro h
  unfold LegalEffectAllowed SignatureAllowed at h
  cases h.1.1

/- LB-06b (E-LB-3): ИИ-агент никогда не может закрыть резолюцию даже при наличии флага подтверждения. -/
theorem ai_agent_never_closes_resolution
    (kind : ResolutionEventKind) (ev : MchdEvidence) (mchdRevoked : Bool)
    (acc : HumanOwnerAcceptance) :
    ¬ ClosureAllowed .aiAgent kind ev mchdRevoked acc := by
  intro h
  unfold ClosureAllowed SignatureAllowed at h
  cases h.1.1

/- LB-07 (E-LB-1): канонический конструктор записи журнала Меркла гарантирует соблюдение контура 152-ФЗ
   (отсутствие открытых ПДн и использование pii_token) без тавтологии P -> P. -/
/- LB-05c (E-LB-3): закрытие резолюции требует субъекта-человека, события RESOLUTION_CLOSED
   и подтверждения владельца. Восстановлена в v66.3.0 (ссылка в векторе PC-20). -/
theorem closure_requires_human_owner_acceptance
    (actor : LegalActor) (kind : ResolutionEventKind)
    (ev : MchdEvidence) (mchdRevoked : Bool) (acc : HumanOwnerAcceptance)
    (h : ClosureAllowed actor kind ev mchdRevoked acc) :
    actor = .human ∧ kind = .resolutionClosed ∧ HumanOwnerAccepted acc := by
  simp only [ClosureAllowed, SignatureAllowed] at h
  exact ⟨h.1.1, h.2.1, h.2.2⟩

/- E-LB-1: в неизменяемую цепочку Меркла попадает только хеш токена ПДн, не сами ПДн.
   Восстановлена в v66.3.0 (ссылка в векторе PC-23). -/
theorem raw_pii_never_enters_immutable_ledger
    (entryId piiTokenHash vaultEpochId merkleRoot : Nat) :
    PiiContourValid
      (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).rawPiiInMerkle
      (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).piiTokenUsed ∧
    (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).rawPiiInMerkle = false ∧
    (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).piiTokenUsed = true := by
  have h_contour : PiiContourValid
      (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).rawPiiInMerkle
      (mkSanitizedLedgerEntry entryId piiTokenHash vaultEpochId merkleRoot).piiTokenUsed := ⟨rfl, rfl⟩
  exact ⟨h_contour, rfl, rfl⟩

theorem russian_law_priority_over_eidas :
    NormOverrides .rf63 .eidas ∧
    NormOverrides .rf152 .eidas ∧
    (¬ NormOverrides .eidas .rf63) ∧
    (¬ NormOverrides .eidas .rf152) ∧
    (¬ NormOverrides .rf63 .rf152) := by
  refine ⟨NormOverrides.rf63OverEidas, NormOverrides.rf152OverEidas, ?_, ?_, ?_⟩
  · intro h; cases h
  · intro h; cases h
  · intro h; cases h

/- LB-09 (усиленный, №105): связная правовая оговорка одним универсальным инвариантом. -/
theorem legal_baseline_soundness (checkedAtUtc ttlSec : Nat) (h_ttl : ttlSec > 0) :
    SignatureAllowed .human (.cprrVerified checkedAtUtc ttlSec true) false ∧
    (∀ ev r, ¬ SignatureAllowed .aiAgent ev r) ∧
    (∀ actor ev, ¬ SignatureAllowed actor ev true) ∧
    (∀ actor r, ¬ SignatureAllowed actor .unverifiedClaim r) ∧
    (¬ AiMayEmit .resolutionSigned) ∧
    (¬ AiMayEmit .resolutionClosed) ∧
    (∀ actor kind ev r, ¬ ClosureAllowed actor kind ev r .missing) ∧
    NormOverrides .rf63 .eidas ∧
    NormOverrides .rf152 .eidas := by
  exact ⟨
    human_owner_of_mchd003_may_sign checkedAtUtc ttlSec h_ttl,
    ai_agent_is_not_a_signatory,
    revoked_mchd_forbids_signature,
    unverified_mchd_forbids_signature,
    ai_cannot_emit_signed_resolution,
    ai_cannot_close_resolution,
    missing_human_acceptance_forbids_closure,
    NormOverrides.rf63OverEidas,
    NormOverrides.rf152OverEidas
  ⟩

/- LB-10 (Q-05, ст. 21 152-ФЗ): криптошредирование записей ПДн во внешнем хранилище edms_pii_vault
   не изменяет merkleRoot неизменяемого журнала и сохраняет валидность контура 152-ФЗ. -/
/- E-LB-4 (ст. 21 152-ФЗ): криптошредирование удаляет ПДн и меняет эпоху ключа,
   не трогая неизменяемую запись журнала Меркла. Восстановлена в v66.3.0 (ссылка в векторе PC-24). -/
theorem crypto_shredding_preserves_merkle_root
    (state : LedgerWithVault)
    (h_sanitized : PiiContourValid state.entry.rawPiiInMerkle state.entry.piiTokenUsed) :
    (shredPiiVault state).entry.merkleRoot = state.entry.merkleRoot ∧
    (shredPiiVault state).vault.activePiiRecords = 0 ∧
    (shredPiiVault state).vault.vaultEpochId = state.vault.vaultEpochId + 1 ∧
    PiiContourValid (shredPiiVault state).entry.rawPiiInMerkle (shredPiiVault state).entry.piiTokenUsed := by
  have h_root : (shredPiiVault state).entry.merkleRoot = state.entry.merkleRoot := rfl
  have h_records : (shredPiiVault state).vault.activePiiRecords = 0 := rfl
  have h_epoch : (shredPiiVault state).vault.vaultEpochId = state.vault.vaultEpochId + 1 := rfl
  exact ⟨h_root, h_records, h_epoch, h_sanitized⟩

end FrontierDoc.Formal.LegalBaseline
