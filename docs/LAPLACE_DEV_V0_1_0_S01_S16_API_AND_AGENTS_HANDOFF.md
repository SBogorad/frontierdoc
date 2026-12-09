# Handoff: Единый JSON-контракт HTTP API (S-01 + S-16) и финальный AGENTS.md (dev/v0.1.0)

- **Ветка:** строго `dev/v0.1.0` (`release_tag_freeze: BY_OWNER_ONLY`, `BUILD_APK=0`, `src/` заморожен по ADR-001)
- **Лицензия:** Clean-Room MIT | **Пересечения со сборкой 1885 и `s01_s16_tdd_r1`:** `0`

## Состав пакета (`frontierdoc_laplace_dev_v0_1_0_s01_s16_api_contract_and_agents_r1.zip`)

1. `contracts/s01_s16_http_api_contract_v1.json` — точный HTTP/JSON-контракт 1-в-1 для Hermes (бэкенд) и Архимеда (UI):
   - Общая обёртка успеха (`ok: true`, `schema_version`, `data`, `audit_id`) и ошибки (`ok: false`, `error: {code, http_status, message, state_unchanged}`);
   - **S-01 (`/api/s01`):** 11 маршрутов (`GET /documents`, `GET /documents/:doc_id`, `PATCH /body`, `POST /attachments`, `POST /revoke`, `POST /register`, `POST /branches/:branch_id/resolve`, `POST /branches/:branch_id/discard`, `DELETE /documents/:doc_id` -> безусловный `405`, `POST /restore`, `PATCH /agent-processing` + `/agent-text` + `/read-log`), 11 кодов ошибок (включая `404 DOCUMENT_NOT_FOUND` с запретом `403`) и точная проекция карточки UI (`sections_tz37_s7`, `branch_graph_b10`, `conflict_fields`, `discarded`, `merges`, `route_and_resolutions`, `read_log`, целочисленный `version`), сверенная с `s01_document_card_preview_v1_0_1`;
   - **S-16 (`/api/s16`, `ui_in_v1: false`):** 4 маршрута (`POST /graph/import`, `PATCH /graph/nodes/:code`, `GET /graph/state`, `POST /analyze`), 3 состояния (`has_links` / `no_links` / `not_analyzed`), 4 кода ошибок (`404`, `422 DLP_RAW_PII_REJECTED`, `403`, `422 INVALID_STAGE`), жёсткие инварианты `snapshot_stored: false`, `events_emitted: 0`, `org_forecast_present: false`.
2. `AGENTS.md` — финализированный сжатый корневой регламент (**64 строки**, в коридоре 60–100, **0** упоминаний `v66.x`), учтены оба замечания Архимеда (`node scripts/test_*.mjs`, закрытый блок тройных кавычек перед разделом 5) и добавлены ссылки на **ADR-010** (`FRONTIERDOC_HISTORICAL_1885=0|1`, `verify_adr010_historical_isolation.py`).
3. `scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py` — stdlib-верификатор (`python3 -O`), 13 RED-мутаций (`--self-test` и `--self-test --repo-mode`), кросс-сверка с `s01_s16_tdd_r1`.
4. `manifest.json` — SHA-256 всех файлов пакета (не коммитится в корень репо благодаря `--repo-mode`).

## Команды проверки (Zed / Hermes / Архимед)

```bash
python3 -O scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py --repo-root . --repo-mode
python3 -O scripts/verify_dev_v0_1_0_s01_s16_api_contract_and_agents.py --repo-root . --self-test --repo-mode
```
