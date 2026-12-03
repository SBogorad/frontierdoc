/-
  FrontierDoc — SignalingAndDogfoodingInvariants.lean (Веха v57.0.0)

  Отдельный companion-пакет формальной спецификации контура Dogfooding
  (реестр документации и ветки обсуждений) и лёгкого WebRTC P2P-сигналинга.

  Назначение:
  - зафиксировать 7 инвариантов SD-01..SD-07 на чистом Lean 4.9.0 без внешних импортов
    (конструктивные доказательства без пропусков и допущений);
  - согласовано с контрактом FrontierDoc.Security.V57TrustGuard («Эгида», №165);
  - НЕ изменять замороженный formal/FrontierDocInvariants.lean
    (32 модуля Слоя I, 109 шифров, 33 theorem, 93/93 мутаций);
  - учитываться в scripts/docs_as_code_sync.py отдельным счётчиком (SignalingDogfooding: 7/7).

  Импорт намеренно опущен: файл собирается в Lean 4.9.0 без Mathlib.
-/

namespace FrontierDoc.Formal.SignalingAndDogfooding

/-- Статусы документа в едином Реестре документации Dogfooding. -/
inductive RegistryStatus where
  | inReview : RegistryStatus
  | active : RegistryStatus
  | archived : RegistryStatus
  deriving DecidableEq, Repr

/-- Режим транспорта видеосвязи. -/
inductive TransportMode where
  | p2pMesh : TransportMode
  | sfu : TransportMode
  | unknown : TransportMode
  deriving DecidableEq, Repr

/-- Роль источника токена (человек или ИИ-агент). -/
inductive ActorKind where
  | human : ActorKind
  | aiAgent : ActorKind
  deriving DecidableEq, Repr

/-- Предикат допустимости ретрансляции SDP Offer/Answer сигнальным сервером:
    подпись Ed25519 валидна, срок не истёк, nonce не использовался ранее. -/
def SdpRelayAllowed (sigValid nonceSeen : Bool) (nowUnix expiresAt : Nat) : Prop :=
  sigValid = true ∧ nonceSeen = false ∧ nowUnix ≤ expiresAt

/-- Предикат допустимости подключения участника к P2P Mesh-комнате (лимит <= 5). -/
def P2pRoomJoinAllowed (currentPeers maxPeers : Nat) : Prop :=
  maxPeers ≤ 5 ∧ currentPeers < maxPeers

/-- Честный расчёт флага сквозного шифрования (E2EE) по Инварианту 2 «Эгиды». -/
def transportBadgeE2ee (mode : TransportMode) (sframeEnabled : Bool) : Bool :=
  match mode with
  | .p2pMesh => true
  | .sfu => sframeEnabled
  | .unknown => false

/-- Серверное определение авторства комментария строго по проверенному токену (Инвариант 4 «Эгиды»):
    подставное поле clientClaimed из тела запроса полностью игнорируется. -/
def resolvedAuthorKind (tokenActorKind _clientClaimed : ActorKind) : ActorKind :=
  tokenActorKind

/-- Допустимые переходы статусов одной версии документа в Реестре (архив необратим на месте). -/
def RegistryTransitionAllowed (fromSt toSt : RegistryStatus) : Prop :=
  match fromSt, toSt with
  | .inReview, .active => True
  | .inReview, .archived => True
  | .active, .archived => True
  | _, _ => False

/- ===========================================================================
   7 ТЕОРЕМ СИГНАЛИНГА И DOGFOODING (SD-01 .. SD-07)
   =========================================================================== -/

/- SD-01: ретрансляция SDP гарантирует валидную подпись Ed25519, свежий nonce и неистёкший TTL. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem valid_sdp_relay_requires_sig_freshness_and_fresh_nonce
    (sigValid nonceSeen : Bool) (nowUnix expiresAt : Nat)
    (h : SdpRelayAllowed sigValid nonceSeen nowUnix expiresAt) :
    sigValid = true ∧ nonceSeen = false ∧ nowUnix ≤ expiresAt := by
  unfold SdpRelayAllowed at h
  exact h

/- SD-02: просроченный (nowUnix > expiresAt) или повторный (nonceSeen = true) SDP всегда отклоняется. -/
theorem expired_or_replayed_sdp_always_denied
    (sigValid : Bool) (nowUnix expiresAt : Nat) :
    (¬ SdpRelayAllowed sigValid true nowUnix expiresAt) ∧
    (nowUnix > expiresAt → ¬ SdpRelayAllowed sigValid false nowUnix expiresAt) := by
  refine ⟨?_, ?_⟩
  · intro h
    unfold SdpRelayAllowed at h
    cases h.2.1
  · intro h_exp h
    unfold SdpRelayAllowed at h
    omega

/- SD-03: после допуска нового участника число пиров в P2P Mesh-комнате строго не превышает 5. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem p2p_mesh_peer_cap_bounded
    (currentPeers maxPeers : Nat)
    (h : P2pRoomJoinAllowed currentPeers maxPeers) :
    currentPeers + 1 ≤ 5 := by
  unfold P2pRoomJoinAllowed at h
  omega

/- SD-04 (Инвариант 2 «Эгиды»): режим SFU без SFrame никогда не маркируется как E2EE,
   а прямой канал P2P Mesh всегда имеет сквозное шифрование DTLS-SRTP. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem sfu_without_sframe_is_never_e2ee :
    transportBadgeE2ee .sfu false = false ∧
    transportBadgeE2ee .p2pMesh false = true := by
  unfold transportBadgeE2ee
  exact ⟨rfl, rfl⟩

/- SD-05 (Инвариант 4 «Эгиды»): итоговый author_kind комментария зависит только от серверного токена
   и инвариантен к любому подставному полю clientClaimed в теле запроса. -/
@[deprecated "ADR-008 Step A: tautology; replaced by transition/counterexample proof, removal in v66.2.2"]
theorem comment_author_kind_comes_solely_from_token
    (tokenKind claimA claimB : ActorKind) :
    resolvedAuthorKind tokenKind claimA = tokenKind ∧
    resolvedAuthorKind tokenKind claimA = resolvedAuthorKind tokenKind claimB := by
  unfold resolvedAuthorKind
  exact ⟨rfl, rfl⟩

/- SD-06: архивная версия документа (.archived) не может вернуться в статус «Действует» (.active) на месте. -/
theorem archived_document_cannot_return_to_active_in_place :
    ¬ RegistryTransitionAllowed .archived .active := by
  intro h
  unfold RegistryTransitionAllowed at h
  exact h

/- SD-07: связный инвариант безопасности контура Dogfooding и WebRTC P2P-сигналинга v57.0.0. -/
theorem v57_signaling_and_dogfooding_soundness
    (sigValid : Bool) (currentPeers maxPeers nowUnix expiresAt : Nat)
    (h_room : P2pRoomJoinAllowed currentPeers maxPeers) :
    currentPeers + 1 ≤ 5 ∧
    (¬ SdpRelayAllowed sigValid true nowUnix expiresAt) ∧
    transportBadgeE2ee .sfu false = false ∧
    (∀ claim, resolvedAuthorKind .aiAgent claim = .aiAgent) ∧
    (¬ RegistryTransitionAllowed .archived .active) := by
  exact ⟨
    p2p_mesh_peer_cap_bounded currentPeers maxPeers h_room,
    (expired_or_replayed_sdp_always_denied sigValid nowUnix expiresAt).1,
    sfu_without_sframe_is_never_e2ee.1,
    fun claim => (comment_author_kind_comes_solely_from_token .aiAgent claim .human).1,
    archived_document_cannot_return_to_active_in_place
  ⟩

end FrontierDoc.Formal.SignalingAndDogfooding
