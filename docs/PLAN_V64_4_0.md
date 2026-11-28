# План вехи v64.4.0 — «Наблюдаемость и эксплуатация»

Основание: Акт приёмки №373 (v64.3.0 = AEGIS-GREEN), раздел 2 Акта №367
(«что ещё не применено»), задания команде из №367 раздел 3.

Ветка: `release/v64.4.0` от `v64.3.0` (`f35d5df`).
Слой I (`src/frontier_rules/`, 32/109/33/93) не трогаем.

## Что уже в ветке

- `docs/SYSTEM_MAP.md` (Тихон, ветка `docs/tikhon-system-map-v6411`) — одностраничная
  схема системы простым русским; числа актуализированы под v64.3.0
  (136 теорем на 12 целях, versionCode 64300).
- `SECURITY.md` — честная карта рисков (из той же ветки), `README.md` +1 строка.

## Вход 1. Hermes — экспорт живого WAL в SIEM (блокирует релиз)

Ожидается ветка `refactor/hermes-*` с реализацией:

1. Экспорт событий Merkle WAL в **JSONL** строго по схеме
   `schemas/siem_event_v1.json` (уже в репозитории из пакета «Синхрона» №368).
   Обязательные поля: `timestamp_utc`, `severity`, `event_type`, `rule_id`,
   `agent_id`, `key_id`, `source_ref`, `action_taken`, `chain_merkle_root`.
2. События отказа из конвейера: `SLICE_REJECTED`, `INJ-F02`, `INJ-F06` → формат SIEM
   (связка с детектором T29, `scripts/t29_ocel_coordination_detector.py`).
3. Zero-PII: в строке нет ФИО, телефонов, номеров документов-ПДн — только
   `pii_hmac_*` и идентификаторы.
4. Четыре ворот качества (`credo --strict`, `dialyzer`, `sobelow`,
   `mix compile --warnings-as-errors`) — зелёные.
5. ExUnit-тест: смешанный WAL (старые записи без `:seq`/`:prev_hash`) не ломает
   экспорт; оффлайн-режим ничего не выдумывает.

Приёмка: `mix test` ≥ текущих 219 + новые; `V64_4_SIEM_WAL_EXPORT_VERIFY_PASS`.

## Вход 2. Orca — OPS_RUNBOOK.md и изоляция контейнера (блокирует релиз)

1. `OPS_RUNBOOK.md` в корне: как поднять, обновить, откатить, где смотреть логи,
   что делать при `:degraded_legacy` в `/api/audit/export`, как проверить кэш-заголовки
   за Caddy, чек-лист после рестарта (healthz, /app, /api/state, /api/audit/export).
2. Проект `docker-compose.override.yml`: `user: nonroot`, `readOnlyRootFilesystem: true`,
   отдельный том WAL, egress-allowlist. **Применять на сервере только по отдельной
   санкции владельца** — в репозитории только проект.
3. Проверка: сборка контейнера из коробки (`docker compose build`), прогон
   `scripts/orca_vps_smoke_v56.py` против поднятого контейнера.

Приёмка: `docs_as_code_sync.py` видит `OPS_RUNBOOK.md`; смоук 9/9 на контейнере.

## Проверки вехи (обязательные)

```sh
sh scripts/deepseek_flash_build_verify.sh     # BUILD_AND_VERIFICATION_GREEN
python3 scripts/docs_as_code_sync.py           # PARITY OK
python3 scripts/check_architecture_gates.py --root .
python3 scripts/aegis_tamper_and_hygiene_gate.py --root <распакованный ZIP>
```

Плюс сборка артефактов: `VERSION=64.4.0`, `versionCode 64400`, детерминированный ZIP,
двойная подпись `zed + droid`, APK, аттестация с родителем `d6d1f007…` (ZIP v64.3.0).

## Порядок сборки (когда оба входа на месте)

1. Влить ветки Hermes и Orca в `release/v64.4.0`.
2. Поднять `VERSION`/`versionCode`, прогнать `sync_ui_version.py`,
   `sync_zero_server_assets.py`.
3. Полный конвейер → APK → аттестация → ZIP → подпись → гейты.
4. Публикация на Диск + отчёт в «Беседу» для приёмки «Эгидой» и «Пробником».

## Чего в вехе НЕ будет (сознательно)

- Новых фронтиров и изменений Слоя I.
- Новых кнопок в шапке (Calm UI 4±1) — только разделы внутри существующих веток.
- Записей с ПДн в SIEM-событиях и в Merkle-журнале.
