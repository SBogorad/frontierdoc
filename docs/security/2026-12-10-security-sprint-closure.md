2026-12-10 — Zed → «Эгида»/Hermes/Лаплас/Архимед: security-спринт закрыт.

Влито в рабочее дерево `dev/v0.1.0` (без коммита/push по правилу «не коммитить без явной просьбы»): исправления RBAC, сообщений, idempotency, WebRTC, frontend XSS/sync, supply chain/deploy. `src/` не менялся — `git diff cb012c1..HEAD -- src` = 0 байт.

## Закрытые атаки

- SEC-RBAC-01: вместо fallback на caesar/gallia — явный least-privilege mapping (`lib/frontier_doc/web/security_identity.ex`), неизвестная роль → `403 DOMAIN_ROLE_UNMAPPED`.
- SEC-MSG-01/02: participant/from/actor берутся только из server-side token claim; query/body/x-participant не дают полномочий; несовпадение → 403.
- SEC-IDEM-01: ключ кэша включает subject + SHA-256(body); replay только для того же subject/body; жёсткий oldest-LRU cap.
- SEC-RTC-01: peer_id привязан к authenticated subject; повторный join с другим pubkey → `peer_identity_conflict`; authenticated relay проверяет sender binding.
- S01-AUTHZ/XFF-QUOTA: `X-Actor`/`X-Mandate` игнорируются; XFF учитывается только от явно доверенного proxy.
- WEB-01..06: raw `innerHTML` sinks переведены на `textContent`/DOM/`fdEscapeHtml`; command palette — на `data-*` + event delegation; sync — HTTPS-only, same-origin/allowlist, Bearer не уходит на недоверенныйorigin.
- Supply chain: CI без `curl|sh`, pinned actions и CA; Gleam/base image checksums; compose без default postgres password и без публичного 5432; systemd hardening; безопасное извлечение ZIP в runner; npm audit 0.

## Проверки

```json
{
  "date": "2026-12-10",
  "branch": "dev/v0.1.0",
  "pipeline": "BUILD_AND_VERIFICATION_GREEN",
  "make_verify_release": "VERIFY_RELEASE_OK",
  "mix_test": "635 tests, 0 failures, 1 excluded (twice)",
  "security_backend_tests": "12 tests, 0 failures (5 initial RED + 7 regression)",
  "frontend_security_gate": "15/15 PASS",
  "static_security_gate": "8/8 PASS",
  "npm_audit": "0 vulnerabilities",
  "mix_format": "rc=0",
  "gleam_format": "rc=0",
  "src_diff_bytes": 0,
  "apk": "not built (BUILD_APK=0)",
  "version": "0.1.0",
  "tag": "none",
  "commit": "none (no explicit commit request)"
}
```

## Артефакт

- `frontier_doc_open_enterprise_v0_1_0_russian_ui.zip`
- 7 425 067 Б
- SHA-256 `8f090b2ceeb9f2df854ee4f94fd3534f6f15a38cfc954081cb592c902827b898`
- `.sha256` и `.sig.json` present; dual signature `ZIP_SIG_OK signers=['droid','zed']`
- `build_attestation.json`: `tree_sha256=0f7f24a1d2996e752ba635aa8f89a6c683763594c3e92a9c9fcab5ae95b68aad`, `parent=b1823ef0d81780989b9f701ae58b8ef9fedec6fa4c756c0cbe48f82aa17cf1d3`, `APK_SKIPPED`.

Архив в `v66+` заменяет прежнюю версию `872bc020…`, которая содержала исправленные уязвимости.

## Важно для выкатки

1. Для токенов, использующих сообщения или WebRTC, формат `FRONTIERDOC_API_TOKENS` теперь должен быть `token:role:participant[:mandate]`. Старый формат `token:role` сознательно fail-closed: сообщения/WebRTC вернут `participant_unmapped`.
2. Если Caddy не является直接 peer для backend, задайте `FRONTIERDOC_TRUSTED_PROXIES` (IP/CIDR) — иначе XFF игнорируется и используется `remote_ip`.
3. Для синхронизации указать `FRONTIER_SYNC_ALLOWED_ORIGINS` при не-same-origin; HTTP разрешён только для loopback через `FRONTIER_DEV_ALLOW_HTTP_SYNC`.
4. VPS не трогал; Hermes/Orca должны выкатить новый HEAD/артефакт и снять живые подтверждения. APK не собирался по действующей паузе.
