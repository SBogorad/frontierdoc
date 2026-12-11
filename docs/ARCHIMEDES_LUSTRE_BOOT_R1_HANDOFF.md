# Архимед — Пакет P1: Включение Lustre 5 на живом /app (`priv/ui/lustre_boot.js`)

- **Package ID:** `frontierdoc_archimedes_dev_v0_1_0_lustre_boot_r1`
- **Baseline:** `frontier_doc_open_enterprise_v0_1_0_russian_ui.zip` (`f43447d`, SHA-256 `92af64f0d071d527bdc6f9ff62db3930ce11d1e92d16d685c00bd0a9de2f00ce`)
- **Основание:** Директива Эгиды `2026-12-11-dev-v0.1.0-aegis-task-dispatch-lustre-boot-hud-and-mcp-contracts` (Раздел 1)

## Состав изменений (0 байт в `src/`, `lib/`, `formal/`, `packages/shared_contracts/`)
1. `priv/ui/lustre_boot.js` — внешний модульный загрузчик (без inline-скриптов, строго под CSP `script-src 'self'`): читает `/app/static/lustre/build_manifest.json` с fallback на `/app/static/lustre/frontierdoc_ui.js`, импортирует бандл и безусловно скрывает `.fd-legacy-shell` / `[data-legacy="1"]` (`fd-hidden`, `hidden`, `aria-hidden="true"`, `html[data-lustre-mounted="1"]`).
2. `priv/ui/app.html` — подключён `<script type="module" src="/app/static/lustre_boot.js"></script>`, добавлен резервный CSS-guard `html[data-lustre-mounted="1"]`.
3. `priv/ui/app_lustre.html` — inline `<script type="module">` заменён на внешний `<script type="module" src="/app/static/lustre_boot.js"></script>`.
4. Мобильное зеркало синхронизировано побайтово: `deploy/mobile/public/app/index.html`, `deploy/mobile/public/app/static/lustre_boot.js`, `deploy/mobile/public/app/static/lustre/build_manifest.json`, `deploy/mobile/public/app/static/sw.js`.
5. `priv/ui/sw.js` — добавлен `/app/static/lustre_boot.js` в `PRECACHE_URLS` (паритет `verify_v66_3_2_ui_apk_wiring_gate.py`).
6. `scripts/audit_priv_ui_dead_files.mjs` и `scripts/test_dev_v0_1_0_stage1_cms_ai_ui_r1.mjs` — актуализированы под `lustre_boot.js` и контроль CSP/зеркала.
