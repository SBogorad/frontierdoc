# Laplace `cms_ai_acl_promotion_r2_1` (dev/v0.1.0)

- Supersedes: `frontierdoc_laplace_dev_v0_1_0_cms_ai_acl_promotion_r2.zip` (`8c5c0917...`)
- Scope: synchronizes S-01 archival route per owner clarification (`2026-12-11-dev-v0.1.0-owner-clarification-caddy-lustre-compile-archive`) without adding new static gates (total gates remains 74).
- `contracts/s01_s16_http_api_contract_v1.json`: keeps `S01-EP-09` (`DELETE /api/s01/documents/:doc_id` -> unconditional `HTTP 405 PHYSICAL_DELETE_FORBIDDEN`, `success_status: null`) and adds `POST /api/s01/documents/:doc_id/archive` (`HTTP 200`, `status: archived`) under `S01-EP-10.companion_endpoints` so existing 11-endpoint S-01 gates stay GREEN.
- `contracts/cms_group_command_api_v1.json` (`v1.2.0`): adds `s01_document_archive_contract` (`POST /api/s01/documents/:doc_id/archive` + `DELETE` 405 guard + `ui_must_not_call_delete_for_archive: true`).
- `scripts/verify_cms_assistant_acl_and_promotion_gates.py`: validates both contracts and adds `M13_S01_DELETE_USED_FOR_ARCHIVE` (`13/13 RED_OK`).
