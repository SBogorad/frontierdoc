# FrontierDoc v66.3.0 — S-01 DocumentRegistry Formal Invariants & Diff Vectors v1.1 (Laplace, aligned 1:1 with Archimedes #675)

- **Основание:** Решение DEC-002 (#673) + канонический контракт «Архимеда» (#675 `contracts/s01_document_registry_v1.json`). Слой I `src/` не затронут (`ADR-001`).
- **Модуль Lean 4 (`formal/DocumentRegistryInvariants.lean`):** 7 индуктивных/переходных/контрпримерных теорем (`-- @verifies`, Lean 4.9.0 `Init`, 0 `sorry`/`axiom`/`native_decide`/`@[deprecated]`, `LEAN_NONTRIVIALITY_PASS --strict-verifies`). Синхронизированы `broadcasted -> cancelled` (`human_verified`), `PARENT_LEGAL_HOLD_BLOCKED` и `CONTEXT_SHA256_MISMATCH`.
- **Дифференциальные векторы (`fixtures/s01_document_registry_diff_vectors_v1_1.json`):** 14 кейсов (`S01-V01..S01-V14`) с точными кодами отказов, UUID v4, `pii_tok_<hex>` и реальными `context_sha256` по формуле `s01_parent_ctx_v1|...` (подтверждён паритет с золотым `S01-CTX-GOLD-01` «Архимеда»).
- **Проверка:** `python3 scripts/verify_s01_document_registry_pack.py`
