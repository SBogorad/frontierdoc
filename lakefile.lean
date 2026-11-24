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
