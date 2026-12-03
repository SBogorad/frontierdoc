## v66.1.2 — защищённая шина решений и две правки после живой приёмки

Релиз закрывает инженерные долги по безопасной шине обмена решениями и убирает два дефекта, найденные живой приёмкой. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что вошло

- **Шина решений `interop_event_v1`.** `contracts/interop_event_v1.json` + `FrontierDoc.Security.InteropBusReferee`: поток `:project_governance`, физически изолированный от юридического Merkle WAL и EvidenceBundle (REF-09). Новой вкладки UI не создаётся.
- **BUS-01..06 (пакет «Лапласа»).** `FrontierDoc.Governance.BusInvariants`, 12 тестов; верификатор пакета — 3/3 проверки и 8/8 контрольных мутаций «красный → зелёный».
- **`ReleaseArtifactVerifier` + `AuthBusVerifier` (Hermes).** Ed25519, проверка `X-Timestamp` ±60 с **до** чтения ключа, инвариант BUS-06 (сверка `fingerprint_sha256` с вычисленным из `ed25519_pub_b64`), fail-closed `503 KeyRegistryUnavailable`.
- **Корпус паритета расширен.** PC-25/PC-26 в группе `C_legal_baseline_invariants` — 207 кейсов; база PC-01..PC-24 остаётся первыми 24 записями и неизменна.
- **Демо-прокси больше не верит клиенту.** Стоимость считается на сервере по длине запроса (`0.002 + 0.00002 × байт`), к списанию идёт `max(server, client)`. Занизить `estimated_cost_usd`, чтобы обойти `$0.50`/сутки, нельзя; завысить — можно.
- **Убраны три `TypeError` на холодном старте.** Двенадцать мест инъекции `<style>` получили null-check `document.head` и отложенную вставку по `DOMContentLoaded` — класс «`Cannot read properties of null (reading 'style')`» в WebView устранён целиком (F-20).
- **Карта 1897 г.:** счёт покрытия сведён с источником (44 оцифровано + 46 без цифр + 3 несопоставленных = 93 губернии), sidecar согласован с байтами в обоих путях.

CRDT-доска в релиз не входит — отложена на v66.2+.

### Проверки

| Гейт | Результат |
| --- | --- |
| `mix test` | 379 / 0 |
| `p5_fail_closed_v66.mjs --strict-codes` | 0 из 37 |
| `ui_path_probe_v66_failclosed.js` | FAIL_CLOSED_OK |
| `ui_path_probe_v66.js` | exit 0 (0/180) |
| `test_v66_1_ui_sections.mjs` | PASS |
| Gate 4 + `tests_py` | PASS / 9 OK (8 мутаций) |
| `parity_corpus_verify.py` | 207 / 207 |
| `verify_interop_bus_contract.py` | PASS |
| `verify_v66_1_bus_invariants_pack.py` | 3/3 + 8/8 |
| `verify_gates_wired.py` | 53 подключено, 3 объяснены |
| `check_architecture_gates.py` (+ `--zip`) | OK, Слой I PASS |
| `lint_ui_code_literals.py --strict` | 0 |
| `mutation_verify.py` | 93/93 (запуск отдельно от упаковки) |
| `verify_attestation.py` / `ZIP_SIG` | OK / 2 подписи |

Все проверки продублированы на распакованном ZIP в пустом `/tmp`.

**Паритет ZIP ↔ APK:** `app.js` — 228 995 Б, `902a939c…`, побайтово равен; карта v9.1 — 1 775 535 Б, `c2c4beab…`, побайтово равна.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_1_2_russian_ui.zip` | 3 948 203 | `17ddf8db0a6079dd736698b1194f4454d9ba32dfe07ac32044eb8ed6725c1768` |
| `frontierdoc-offline-v66.1.2.apk` | 4 621 473 | `e9855cf6b84e98ae8a0a3882724dcf475efe19724aefffee67de4af7399f92a9` |
| `deploy_manifest_v66.1.2.json` | — | `914c013e726c70da01f89f36f2b5a6865fe4fe54e4c5b4afc813c9d735f087b8` |

- APK: `versionCode` 66102, `versionName` 66.1.2 (API 36).
- ZIP подписан дважды: `zed` + `droid` (`ZIP_SIG_OK`).
- `tree_sha256` = `955d07eca081999b4cc683df19c94b2757e785801dd72d2a978766af8d4faf3d`, родитель — ZIP v66.1.1 `0ba806b0…`.
- `mutation_score` = 93/93.
- Коммит релиза: **`a4e1b891`** (тег `v66.1.2` указывает строго на него), влит в `main` как `0c74302`.

### Отпечатки ключей доверия

- `zed` Ed25519: `bf3bd9591a1e4d11cd9e96434bc28fbb8d73f83c3cf86651efacda8836f950f5`
- `droid` Ed25519: `5eb1787e62ed105a63ee1a4a6f23aa0239d0595e0fe6711b0b3d1f20c88e36ce`
- Сертификат APK SHA-256: `80d22bb18688d3a5813ebe4c5edcf741f0b01452f03ca2ac8dd7468a243c270f`

### Ограничение

Проект не готов к промышленной эксплуатации (см. `SECURITY.md`). Демо-помощник требует заданных `FRONTIER_DEMO_AI_KEY` и `FRONTIER_DEMO_AI_URL`; без них он отвечает `503`, а не «пустым успехом».