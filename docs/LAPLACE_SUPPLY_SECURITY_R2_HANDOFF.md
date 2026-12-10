# Laplace Supply/Release Security Patch r2 (`dev/v0.1.0 @ 9da2560`, поверх `supply_security_r1`)

Заменяет `frontierdoc_laplace_dev_v0_1_0_supply_security_r1.zip` (`4da1f2f16e426e7e8023bd5c962ec09c74d196b29d823c72daf14ff506fbea7a`), не затрагивая `lib/`, `priv/ui/`, `src/` и общий `scripts/test_security_audit_20261210.mjs`:

1. **`CLEAN_WORKTREE_GUARD` (`scripts/release_artifact_finalize.sh`):** fail-closed (`exit 2`, токен `RELEASE_FINALIZE_FAIL: dirty_worktree`) при непустом `git status --porcelain` до шага `[0/4]`, поверх безусловной проверки `verify_attestation.py` и обязательного parent SHA-256 в release-профиле.
2. **Обязательный SHA-256 по умолчанию (`scripts/run_all_laplace_gates.py`):** при запуске с `--zips-dir` проверка SHA-256 (`expected_sha256` или `<zip>.sha256`) включена всегда без опционального флага; `DEFAULT_REGISTRY` переведён на `contracts/gates_registry_v1.json`; самотест доведён до **7/7** (`T7_ZIP_MISSING_SHA256_BLOCKED_RED`).
3. **`scripts/verify_laplace_supply_security_r2.py`:** 7/7 негативных контролей под `python3 -O` (включая живой прогон грязного и чистого `git`-дерева в `/tmp`).
