## v66.0.5 — fail-closed подписи закрыт полностью

Релиз закрывает все остатки «тихого зелёного» на пути подписи документа. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что исправлено

- **P5.3m — неполный профиль модулей.** Если любого из 13 модулей профиля нет в `e.modules`, проверка больше не пропускается молча: результат получает `ENGINE-INCOMPLETE` («Часть модулей не проверена: N из 13»). Раньше отсутствующий модуль просто исключался, а пустой список нарушений трактовался как разрешение.
- **P6a–P6c — числовая предусловие сумм.** `NaN`, `Infinity` и нечисловая сумма документа или любого `broadcasted`-соседа больше не превращаются в `0` (раньше это делал `Number(v || 0)`). Такой вход даёт жёсткий отказ `ENGINE-INCOMPLETE` с указанием конкретного документа.
- **P5.4a / P5.4c — отказ без причины не путается с мусором.** `allowed:false` без поля `reason_codes` (или с `null`) — это `FRONTIER-UNDECIDED`. Мусорный вердикт (`{}`, строка, `allowed:true` без кодов) — `ENGINE-INCOMPLETE`.
- **База — `oma_failclosed_patch_v7`:** `ENGINE-UNAVAILABLE` / `ENGINE-INCOMPLETE` / `FRONTIER-UNDECIDED`, строгая проверка формы вердикта модуля, `capEvaluated` + живой `policyAgentCap(doc)`, лимит роли человека через мост (`role_limit_rub`).
- **Свежий `priv/ui/app.js`:** пересобран из `ui/` (`gleam build --target javascript` + `bun build --minify`), 228 995 Б; метки `merkle_journal`, «Журнал Меркла» и `imperial_map` проверяются до упаковки ZIP и внутри APK.
- **Упаковка:** `cap copy android` перед `assembleRelease` (без него gradle брал устаревшую копию ассетов и моста в APK не было); `mutation_verify.py` не запускается параллельно со сборкой.

### Проверки

| Гейт | Результат |
| --- | --- |
| `scripts/p5_fail_closed_v66.mjs --strict-codes` | 0 из 37, exit 0 |
| `metamorphic_doc_graph_v66.mjs` (v4) | 83/83 (P1–P4, P5a–P5f, P6a–P6c) |
| `ui_path_probe_v66_failclosed.js` | FAIL_CLOSED_OK (16/16) |
| `ui_path_probe_v66.js` | exit 0 (0/180) |
| `test_v66_ai_cap_parity.mjs` | 5/5 |
| `lint_ui_code_literals.py --strict` | 0 литералов вне блока |
| `check_architecture_gates.py` (+ `--zip`) | OK, Слой I 0 расхождений |
| `mix test` / `gleam test` / `gleam test` (ui) | 321 / 91 / 22 |

Все проверки продублированы на распакованном ZIP в пустом `/tmp`.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_0_5_russian_ui.zip` | 3 412 364 | `f2a21364730df90536be78159ee5e5da6c7962f9e35e4a8b5b54292de6097a18` |
| `frontierdoc-offline-v66.0.5.apk` | 4 146 817 | `baade2e32a63a7cae111cb908da582ea1d961db1dfeee330ec1da661f03701c4` |
| `deploy_manifest_v66.0.5.json` | — | `39cb8a2282a9f8d0a4bd83144cdb52b6bf538fcf3eb91c65267b76fc487e4eb9` |

- APK: `versionCode` 66050, `versionName` 66.0.5 (API 36).
- ZIP подписан дважды: `zed` + `droid` (`ZIP_SIG_OK`, 2 подписи).
- `tree_sha256` = `27ca5c3c3ef1bb8bb3622d5a45c2d206649fe26fc341eab46d2397c5b004bb52`, родитель — ZIP v66.0.4 `24e4d509…`.
- `build_attestation.json`: `ATTESTATION_OK`.
- Коммит релиза: `1b646ed` (ветка `release/v66.0.5`, влит в `main` как `f38e80e`).

### Отпечатки ключей доверия

- `zed` Ed25519: `bf3bd9591a1e4d11cd9e96434bc28fbb8d73f83c3cf86651efacda8836f950f5`
- `droid` Ed25519: `5eb1787e62ed105a63ee1a4a6f23aa0239d0595e0fe6711b0b3d1f20c88e36ce`
- Сертификат APK SHA-256: `80d22bb18688d3a5813ebe4c5edcf741f0b01452f03ca2ac8dd7468a243c270f`

### Ограничение

Проект не готов к промышленной эксплуатации (см. `SECURITY.md`). Офлайн-APK несёт тот же свежий мост и `app.js`, но путь подписи с мостом живёт в веб-консоли `GET /`; APK-оболочка `GET /app` — Lustre-клиент.