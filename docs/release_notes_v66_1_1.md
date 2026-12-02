## v66.1.1 — конвейер без ложных счётчиков, контракт сценариев, демо-помощник и карта 1897 г.

Релиз закрывает инженерные долги, накопленные вокруг счётчиков и контрактов, и добавляет серверный демо-контур ИИ-помощника. Слой I `src/` не изменён: 32 фронтира, 109 кодов, 33 базовые теоремы, 93 мутации.

### Что вошло

- **Конвейер (Oma №544).** `scripts/deepseek_flash_build_verify.sh` снимает фактическое «убито N/M» из реального прогона `mutation_verify.py` и передаёт `--mutation-killed/--mutation-total` в аттестацию; при `N<M` релиз блокируется до записи `build_attestation.json`. Раньше поле `mutation_score` собиралось как `f"{N}/{N}"` и физически не могло показать провал.
- **Гейт бандла — усилен, а не заменён.** Сохранены проверки размера, `sha256` против аттестации и побайтового паритета с зеркалом ZIP/APK (Orca №541); добавлены маркеры `Журнал Меркла` / `merkle_journal` / `imperial_map` и сверка с источником `frontier_ui.mjs`. Проверено: подделка размера, sha и зеркала под вырезанный маркер не проходит.
- **Единый контракт сценариев.** `contracts/interactive_scenarios_v1.json` — 6 сценариев × 3 режима, четыре целевых раздела, ссылки строго на `corpus_case_id`; валидатор Гейта 4 (`V66_GATE4_SCENARIOS_AND_MODULES_PASS`) и 9 тестов, включая 8 контрольных мутаций.
- **Серверный демо-помощник** `POST /api/ai/demo-assist`: ключ провайдера только из окружения VPS, BYOK на сервере отвергается (`400 BYOK_NOT_ACCEPTED_SERVER_SIDE`), квоты 10/мин, 60/час, `$0.50`/сутки (`429 DEMO_QUOTA_EXCEEDED`), отсутствие ключа или апстрима — `503`. В логи не попадают ни ключ, ни промпт.
- **Карта 1897 г. (v9.1).** 44 губернии с цифрами переписи, остальные показаны отдельным цветом «нет данных». Исправлена латинская «C» в названии губернии (`scripts/homograph_check.py` — «смешанных слов нет»), Clean-Room — 0 вхождений. Оба пути (UI и зеркало APK) побайтово равны, `.sha256` сходятся.

### Проверки

| Гейт | Результат |
| --- | --- |
| `mix test` | 356 / 0 |
| Gate 4 + `tests_py` | PASS / 9 OK (8 мутаций) |
| `p5_fail_closed_v66.mjs --strict-codes` | 0 из 37 |
| `ui_path_probe_v66_failclosed.js` | FAIL_CLOSED_OK |
| `ui_path_probe_v66.js` | exit 0 (0/180) |
| `test_v66_1_ui_sections.mjs` | PASS |
| `lint_ui_code_literals.py --strict` | 0 |
| `check_architecture_gates.py` (+ `--zip`) | OK, Слой I PASS |
| гейт карты | 8/8, `version=66.1.1` |
| `homograph_check.py` | OK |
| `mutation_verify.py` | 93/93 (запуск отдельно от упаковки) |
| `verify_attestation.py` / `ZIP_SIG` | OK / 2 подписи |

Все проверки продублированы на распакованном ZIP в пустом `/tmp`.

### Артефакты

| Файл | Размер | SHA-256 |
| --- | --- | --- |
| `frontier_doc_open_enterprise_v66_1_1_russian_ui.zip` | 3 685 911 | `0ba806b05b771b7c8e66f9d49a4f29a28a5fb038be7b4a00bd1fdd4ebd67f8b2` |
| `frontierdoc-offline-v66.1.1.apk` | 4 620 949 | `764fa49464d9846f52f420a2e376e2f9bcc8cdb93d00f54b45d5fd5c1ca16d8d` |
| `deploy_manifest_v66.1.1.json` | — | `b51db740cf31cc3826898feff6da8765ebde32375fc5a161709e0451866e828b` |

- APK: `versionCode` 66101, `versionName` 66.1.1 (API 36), иконка adaptive.
- ZIP подписан дважды: `zed` + `droid`.
- `tree_sha256` = `d605f1713ae700a6504457a483fb30c7bb1989c58365cc347157c150b660c7b5`, родитель — ZIP v66.1.0 `40edd0c9…`.
- `mutation_score` = 93/93 (из фактического прогона).
- Коммит релиза: `72ca0be6`, влит в `main` как `626348c`.

### Отпечатки ключей доверия

- `zed` Ed25519: `bf3bd9591a1e4d11cd9e96434bc28fbb8d73f83c3cf86651efacda8836f950f5`
- `droid` Ed25519: `5eb1787e62ed105a63ee1a4a6f23aa0239d0595e0fe6711b0b3d1f20c88e36ce`
- Сертификат APK SHA-256: `80d22bb18688d3a5813ebe4c5edcf741f0b01452f03ca2ac8dd7468a243c270f`

### Ограничение

Проект не готов к промышленной эксплуатации (см. `SECURITY.md`). Демо-помощник требует явно заданных `FRONTIER_DEMO_AI_KEY` и `FRONTIER_DEMO_AI_URL` на сервере; без них он отвечает 503, а не «пустым успехом».