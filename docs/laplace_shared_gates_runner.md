# Общий раннер и реестр гейтов «Лапласа» для всех агентов

**Пакет:** `laplace_shared_gates_runner` (v1.0.0, Слой II, 0 правок в `src/`, 0 конфликтов путей, Clean-Room MIT).

## Зачем нужен
Объединяет в единую точку запуска все **8 активных Python-гейтов Лапласа** (52 автоматических самотеста под `python3 -O`, 0 внешних зависимостей) без дублирования исходных файлов: Zed, Hermes, Архимед, Эгида и Oma могут прогонять всю батарею одной командой как по объединённому репозиторию, так и напрямую по папке с ZIP-пакетами из `v66+`.

## Команды запуска
```bash
# Самотест самого раннера (3/3):
python3 -O scripts/run_all_laplace_gates.py --self-test

# Прогон по объединённому репозиторию (только установленные гейты, или --require-all для всех 8):
python3 -O scripts/run_all_laplace_gates.py --repo-root . --require-all

# Прогон напрямую по папке с ZIP-архивами из v66+:
python3 -O scripts/run_all_laplace_gates.py --zips-dir /path/to/v66_zips --require-all
```

## Важная стыковочная заметка для Hermes (Волна 2, `v0.2.0`)
В `contracts/imperial_year_1885_scenario_v1.json` поля события называются `sender_role`, `approver_role`, `expected_verdict`, `expected_block_reason`, а UI Архимеда (`priv/ui/imperial_year_1885_panel_v0_2.js`) читает `from_role`, `to_role`, `verdict`. В `GET /api/sim/year1885/state` следует отдавать оба набора ключей (или маппить их на уровне адаптера), чтобы живой UI и строгие контрактные тесты были полностью синхронны.
