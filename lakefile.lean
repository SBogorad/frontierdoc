import Lake
open Lake DSL

package frontierdoc_formal where

-- Реальная машинная проверка формального ядра: lake build компилирует module.
@[default_target]
lean_lib FrontierDocInvariants where
  srcDir := "formal"
  roots := #[`FrontierDocInvariants]

@[default_target]
lean_lib LegalBaselineInvariants where
  srcDir := "formal"
  roots := #[`LegalBaselineInvariants]

-- Companion-пакет цифровых двойников (ADR-005/006/007), отдельный счётчик 6/6.
@[default_target]
lean_lib TwinMeshInvariants where
  srcDir := "formal"
  roots := #[`TwinMeshInvariants]

-- Companion-пакет математики балансировки нагрузки v56.0.0, отдельный счётчик 8/8.
@[default_target]
lean_lib WorkloadBalanceInvariants where
  srcDir := "formal"
  roots := #[`WorkloadBalanceInvariants]

-- Companion-пакет сигналинга и dogfooding v57.0.0, отдельный счётчик 7/7.
@[default_target]
lean_lib SignalingAndDogfoodingInvariants where
  srcDir := "formal"
  roots := #[`SignalingAndDogfoodingInvariants]

-- Companion-пакет движка «Нулевое совещание» v58.0.0, отдельный счётчик 7/7.
@[default_target]
lean_lib PreMeetingInvariants where
  srcDir := "formal"
  roots := #[`PreMeetingInvariants]

-- Companion-пакет стохастического прогноза срывов сроков v58.0.1, отдельный счётчик 7/7.
@[default_target]
lean_lib DeadlineRiskInvariants where
  srcDir := "formal"
  roots := #[`DeadlineRiskInvariants]

-- Companion-пакет статической IA и Табели о рангах МПС v59.0.0, отдельный счётчик 10/10.
@[default_target]
lean_lib IaAndTabelInvariants where
  srcDir := "formal"
  roots := #[`IaAndTabelInvariants]

-- Companion-пакет исторического корпуса ПСЗРИ/МПС v60.0.0, отдельный счётчик 7/7.
@[default_target]
lean_lib HistoricalCorpusInvariants where
  srcDir := "formal"
  roots := #[`HistoricalCorpusInvariants]

-- Companion-пакет графа процессов и протокола обмена агентов v63.0.0 (Письма 32/33), отдельный счётчик 12/12.
@[default_target]
lean_lib ProcessGraphAndProtocolInvariants where
  srcDir := "formal"
  roots := #[`ProcessGraphAndProtocolInvariants]

-- Companion-пакет баланса OCEL/OLAP v64.1.0 (12 теорем OB-01..OB-12), отдельный счётчик 12/12.
@[default_target]
lean_lib OlapBalanceInvariants where
  srcDir := "formal"
  roots := #[`OlapBalanceInvariants]

-- Companion-пакет безопасности агентов и ручного резерва v64.3.0
-- (8 теорем KYA-01..03, T29-01..02, TBL-01..02, MC-01; итого 136 в проекте).
@[default_target]
lean_lib AgentSafetyAndFallbackInvariants where
  srcDir := "formal"
  roots := #[`AgentSafetyAndFallbackInvariants]

-- Companion-пакет защитных инвариантов Verifier и InboundPolicy v64.5.0
-- (VF-01, IP-01; итого 138 теорем на 13 целях).
@[default_target]
lean_lib VerifierAndInboundPolicyInvariants where
  srcDir := "formal"
  roots := #[`VerifierAndInboundPolicyInvariants]

-- Companion-пакет графа документов и доверенностей v65.0.0
-- (DG-01, DG-02; итого 140 теорем на 14 целях).
@[default_target]
lean_lib DocumentGraphAndMandateInvariants where
  srcDir := "formal"
  roots := #[`DocumentGraphAndMandateInvariants]

-- Companion-пакет реестра документов S-01 v66.3.0 (DEC-002, 7 теорем).
@[default_target]
lean_lib DocumentRegistryInvariants where
  srcDir := "formal"
  roots := #[`DocumentRegistryInvariants]

-- dev/v0.1.0: S-01/S-16域名 и витрина 1885 — живые цели lake build (0 imports, Lean 4.9.0).
@[default_target]
lean_lib S01DocumentRegistryInvariants where
  srcDir := "formal"
  roots := #[`S01DocumentRegistryInvariants]

@[default_target]
lean_lib S16ProcessGraphInvariants where
  srcDir := "formal"
  roots := #[`S16ProcessGraphInvariants]

@[default_target]
lean_lib ImperialYear1885SimulationInvariants where
  srcDir := "formal"
  roots := #[`ImperialYear1885SimulationInvariants]
