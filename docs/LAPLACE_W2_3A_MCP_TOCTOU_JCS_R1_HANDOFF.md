# Laplace Handoff — MCP Gateway + TOCTOU (`diff_sha256`/`revision_sha256`) + RFC 8785 JCS (`r1` over `f43447d`)

**Основание:** Директива «Эгиды» `2026-12-11-dev-v0.1.0-aegis-task-dispatch-lustre-boot-hud-and-mcp-contracts`, Раздел 2.
**База:** `f43447d6cb74e03c71ff79339fce3dcdabb769ce` (ZIP `92af64f0d071d527bdc6f9ff62db3930ce11d1e92d16d685c00bd0a9de2f00ce`).
**Границы:** `dev/v0.1.0`, `VERSION=0.1.0`, `BUILD_APK=0`, `0` байт diff в `src/`, `lib/`, `priv/ui/`, `contracts/gates_registry_v1.json`.

## Состав (100% аддитивный поверх `f43447d`, 0 коллизий)
1. `packages/shared_contracts/src/frontierdoc_shared_contracts/external_agent.gleam` — `ExternalAgentScope` (`read`/`draft`/`preview_diff`/`s16_impact`), `membership_epoch`, `StrictTokenized152Fz`, `AuditAttribution` (`external_agent` / `delegated_by`), `HumanSignoffHandoff` с обязательными `diff_sha256` + `revision_sha256`, `verify_signoff_toctou` и `validate_untrusted_draft_payload` (негативный фильтр косвенных prompt-инъекций).
2. `packages/shared_contracts/src/frontierdoc_shared_contracts/canonical_jcs.gleam` — детерминированный RFC 8785 (JCS) с сортировкой ключей, запретом дубликатов ключей и `canonicalize_crdt_commit` для Волны 2.3 (CRDT → Merkle WAL).
3. `packages/shared_contracts/test/external_agent_test.gleam` (8 тестов) + `packages/shared_contracts/test/canonical_jcs_test.gleam` (6 тестов) — итого `+14` новых Gleam-тестов BEAM+JS (всего `39` тестов в `shared_contracts`).
4. `formal/ExternalAgentMcpToctouAndJcsInvariants.lean` — 7 конструктивных теорем Lean 4.9.0 (`MCP-01`..`MCP-07`).
5. `contracts/mcp_tools_manifest_v1.json` — минимальный MCP-манифест с TOCTOU-полями и RFC 8785.
6. `scripts/verify_w2_3a_mcp_toctou_and_jcs.py` — верификатор (`--require-lean`, `16/16` RED→GREEN).

## Команды проверки (Гермес / Zed)
```bash
cd packages/shared_contracts && gleam test --target erlang && gleam test --target javascript   # ожидание: 39 passed, 0 warnings
python3 -O scripts/verify_w2_3a_mcp_toctou_and_jcs.py --require-lean
python3 -O scripts/audit_lean_nontriviality_v66.py .
```
