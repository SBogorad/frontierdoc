import Lake
open Lake DSL

package frontierdoc_formal where

-- Реальная машинная проверка формального ядра: lake build компилирует module.
lean_lib FrontierDocInvariants where
  srcDir := "formal"
  roots := #[`FrontierDocInvariants]

lean_lib LegalBaselineInvariants where
  srcDir := "formal"
  roots := #[`LegalBaselineInvariants]

-- Companion-пакет цифровых двойников (ADR-005/006/007), отдельный счётчик 6/6.
lean_lib TwinMeshInvariants where
  srcDir := "formal"
  roots := #[`TwinMeshInvariants]
